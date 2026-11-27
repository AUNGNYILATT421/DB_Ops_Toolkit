#!/usr/bin/env bash
# Builds a 2-replica Always On Availability Group (ag1) across dbops-sql1 and dbops-sql2:
#   certificates -> mirroring endpoints -> AG with automatic seeding -> database HADemo -> verify replication.
set -euo pipefail

SA=${MSSQL_SA_PASSWORD:-DbOps!Passw0rd}
CERT_PW=${CERT_PASSWORD:-Cert!Passw0rd}
MK_PW=${MASTER_KEY_PASSWORD:-MasterKey!Passw0rd}

q() { # q <node> <sql>
  docker exec "dbops-$1" /opt/mssql-tools18/bin/sqlcmd -C -S localhost -U sa -P "$SA" -b -h -1 -W -Q "$2"
}

for n in sql1 sql2; do
  for i in $(seq 1 60); do
    [ "$(docker inspect -f '{{.State.Health.Status}}' "dbops-$n" 2>/dev/null)" = healthy ] && break
    [ "$i" -eq 60 ] && { echo "dbops-$n not healthy"; exit 1; }
    sleep 5
  done
done
echo "[ha] both nodes healthy"

echo "[ha] sql1: master key + certificate, exported to the shared volume"
q sql1 "
IF NOT EXISTS (SELECT 1 FROM sys.sql_logins WHERE name = 'dbm_login') CREATE LOGIN dbm_login WITH PASSWORD = '$CERT_PW';
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = 'dbm_user') CREATE USER dbm_user FOR LOGIN dbm_login;
IF NOT EXISTS (SELECT 1 FROM sys.symmetric_keys WHERE name = '##MS_DatabaseMasterKey##') CREATE MASTER KEY ENCRYPTION BY PASSWORD = '$MK_PW';
IF CERT_ID('dbm_certificate') IS NULL
BEGIN
    CREATE CERTIFICATE dbm_certificate WITH SUBJECT = 'dbops AG endpoint', EXPIRY_DATE = '2030-12-31';
    BACKUP CERTIFICATE dbm_certificate TO FILE = '/opt/dbops/shared/dbm_certificate.cer'
    WITH PRIVATE KEY (FILE = '/opt/dbops/shared/dbm_certificate.pvk', ENCRYPTION BY PASSWORD = '$CERT_PW');
END"

echo "[ha] sql2: import the same certificate"
q sql2 "
IF NOT EXISTS (SELECT 1 FROM sys.sql_logins WHERE name = 'dbm_login') CREATE LOGIN dbm_login WITH PASSWORD = '$CERT_PW';
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = 'dbm_user') CREATE USER dbm_user FOR LOGIN dbm_login;
IF NOT EXISTS (SELECT 1 FROM sys.symmetric_keys WHERE name = '##MS_DatabaseMasterKey##') CREATE MASTER KEY ENCRYPTION BY PASSWORD = '$MK_PW';
IF CERT_ID('dbm_certificate') IS NULL
    CREATE CERTIFICATE dbm_certificate AUTHORIZATION dbm_user
    FROM FILE = '/opt/dbops/shared/dbm_certificate.cer'
    WITH PRIVATE KEY (FILE = '/opt/dbops/shared/dbm_certificate.pvk', DECRYPTION BY PASSWORD = '$CERT_PW');"

for n in sql1 sql2; do
  echo "[ha] $n: mirroring endpoint on 5022"
  q "$n" "
IF NOT EXISTS (SELECT 1 FROM sys.database_mirroring_endpoints WHERE name = 'hadr_endpoint')
    CREATE ENDPOINT hadr_endpoint STATE = STARTED AS TCP (LISTENER_PORT = 5022)
    FOR DATABASE_MIRRORING (ROLE = ALL, AUTHENTICATION = CERTIFICATE dbm_certificate, ENCRYPTION = REQUIRED ALGORITHM AES);
GRANT CONNECT ON ENDPOINT::hadr_endpoint TO dbm_login;"
done

echo "[ha] sql1: create availability group ag1"
q sql1 "
IF NOT EXISTS (SELECT 1 FROM sys.availability_groups WHERE name = 'ag1')
BEGIN
    CREATE AVAILABILITY GROUP ag1 WITH (CLUSTER_TYPE = NONE)
    FOR REPLICA ON
        N'sql1' WITH (ENDPOINT_URL = N'tcp://sql1:5022', AVAILABILITY_MODE = SYNCHRONOUS_COMMIT,
                      FAILOVER_MODE = MANUAL, SEEDING_MODE = AUTOMATIC, SECONDARY_ROLE (ALLOW_CONNECTIONS = ALL)),
        N'sql2' WITH (ENDPOINT_URL = N'tcp://sql2:5022', AVAILABILITY_MODE = SYNCHRONOUS_COMMIT,
                      FAILOVER_MODE = MANUAL, SEEDING_MODE = AUTOMATIC, SECONDARY_ROLE (ALLOW_CONNECTIONS = ALL));
    ALTER AVAILABILITY GROUP ag1 GRANT CREATE ANY DATABASE;
END"

echo "[ha] sql2: join ag1"
q sql2 "
IF NOT EXISTS (SELECT 1 FROM sys.availability_groups WHERE name = 'ag1')
BEGIN
    ALTER AVAILABILITY GROUP ag1 JOIN WITH (CLUSTER_TYPE = NONE);
    ALTER AVAILABILITY GROUP ag1 GRANT CREATE ANY DATABASE;
END"

echo "[ha] sql1: create HADemo, full backup, add to ag1 (automatic seeding copies it to sql2)"
q sql1 "
IF DB_ID('HADemo') IS NULL
BEGIN
    CREATE DATABASE HADemo;
    ALTER DATABASE HADemo SET RECOVERY FULL;
END"
q sql1 "
IF OBJECT_ID('HADemo.dbo.heartbeat') IS NULL
    EXEC ('USE HADemo; CREATE TABLE dbo.heartbeat (id INT IDENTITY PRIMARY KEY, written_at DATETIME2 DEFAULT SYSUTCDATETIME(), written_on SYSNAME DEFAULT @@SERVERNAME);');
IF NOT EXISTS (SELECT 1 FROM sys.availability_databases_cluster WHERE database_name = 'HADemo')
BEGIN
    BACKUP DATABASE HADemo TO DISK = '/var/opt/mssql/backup/HADemo_seed.bak' WITH INIT;
    ALTER AVAILABILITY GROUP ag1 ADD DATABASE HADemo;
END"

echo "[ha] waiting for sql2 to synchronize"
for i in $(seq 1 60); do
  state=$(q sql2 "SET NOCOUNT ON; SELECT ISNULL((SELECT synchronization_state_desc FROM sys.dm_hadr_database_replica_states
                  WHERE is_local = 1 AND database_id = DB_ID('HADemo')), 'NOT_JOINED')" | tr -d '[:space:]')
  [ "$state" = "SYNCHRONIZED" ] && break
  [ "$i" -eq 60 ] && { echo "[ha] FAIL: state=$state"; exit 1; }
  sleep 2
done
echo "[ha] sql2 state: $state"

echo "[ha] write on primary, read on secondary"
q sql1 "SET NOCOUNT ON; INSERT INTO HADemo.dbo.heartbeat DEFAULT VALUES;"
sleep 2
q sql2 "SET NOCOUNT ON; SELECT TOP (1) CONCAT('row ', id, ' written on ', written_on, ' at ', written_at, ' read on ', @@SERVERNAME)
        FROM HADemo.dbo.heartbeat ORDER BY id DESC"

q sql1 "SET NOCOUNT ON; SELECT CONCAT(ar.replica_server_name, ': ', rs.role_desc, ', ', rs.synchronization_health_desc)
        FROM sys.dm_hadr_availability_replica_states rs JOIN sys.availability_replicas ar ON ar.replica_id = rs.replica_id"
echo "[ha] availability group ready"
