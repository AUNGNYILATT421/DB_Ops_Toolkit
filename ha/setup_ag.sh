#!/usr/bin/env bash
# Builds a 2-replica Always On Availability Group (ag1) across dbops-sql1 and dbops-sql2:
#   per-node certificates -> mirroring endpoints -> AG with automatic seeding -> database HADemo -> verify.
#
# Each node authenticates its endpoint with its OWN certificate and trusts the peer's public certificate,
# mapped to a dedicated login (hadr_login) that has CONNECT on the endpoint.
set -Eeuo pipefail

SA=${MSSQL_SA_PASSWORD:-DbOps!Passw0rd}
HADR_PW=${HADR_LOGIN_PASSWORD:-Hadr!Passw0rd}
MK_PW=${MASTER_KEY_PASSWORD:-MasterKey!Passw0rd}
NODES=(sql1 sql2)

q() { # q <node> <sql>
  docker exec "dbops-$1" bash -c 'if [ -x /opt/mssql-tools18/bin/sqlcmd ]; then exec /opt/mssql-tools18/bin/sqlcmd -C "$@"; else exec /opt/mssql-tools/bin/sqlcmd "$@"; fi' _ -S localhost -U sa -P "$SA" -b -h -1 -W -Q "$2"
}
peer_of() { [ "$1" = sql1 ] && echo sql2 || echo sql1; }

dump_logs() {
  for n in "${NODES[@]}"; do
    echo "----- dbops-$n error log (HADR-related lines) -----"
    docker exec "dbops-$n" grep -iaE "mirroring|endpoint|handshake|availability|hadr|certificate|login attempt" \
      /var/opt/mssql/log/errorlog | tail -40 || true
  done
}
trap 'echo "[ha] FAILED at line $LINENO"; dump_logs' ERR

for n in "${NODES[@]}"; do
  for i in $(seq 1 60); do
    [ "$(docker inspect -f '{{.State.Health.Status}}' "dbops-$n" 2>/dev/null)" = healthy ] && break
    [ "$i" -eq 60 ] && { echo "dbops-$n not healthy"; exit 1; }
    sleep 5
  done
done
echo "[ha] both nodes healthy"
q sql1 "SET NOCOUNT ON; SELECT CONCAT('[ha] SQL Server ', CAST(SERVERPROPERTY('ProductVersion') AS NVARCHAR(128)), ' ', ISNULL(CAST(SERVERPROPERTY('ProductUpdateLevel') AS NVARCHAR(128)), 'RTM'))"

# 1. Each node: master key + its own certificate, public part exported to the shared volume.
#    A fixed START_DATE avoids "certificate not yet valid" during the first handshake.
for n in "${NODES[@]}"; do
  echo "[ha] $n: master key + certificate ${n}_cert"
  docker exec "dbops-$n" rm -f "/opt/dbops/shared/${n}_cert.cer"
  q "$n" "
IF NOT EXISTS (SELECT 1 FROM sys.symmetric_keys WHERE name = '##MS_DatabaseMasterKey##')
    CREATE MASTER KEY ENCRYPTION BY PASSWORD = '$MK_PW';
IF CERT_ID('${n}_cert') IS NULL
    CREATE CERTIFICATE ${n}_cert WITH SUBJECT = '${n} AG endpoint', START_DATE = '2020-01-01', EXPIRY_DATE = '2035-12-31';
BACKUP CERTIFICATE ${n}_cert TO FILE = '/opt/dbops/shared/${n}_cert.cer';"
done

# 2. Each node: login + user that owns the PEER's certificate, so the peer's connection maps to hadr_login.
for n in "${NODES[@]}"; do
  p=$(peer_of "$n")
  echo "[ha] $n: trust ${p}_cert via hadr_login"
  q "$n" "
IF SUSER_ID('hadr_login') IS NULL CREATE LOGIN hadr_login WITH PASSWORD = '$HADR_PW';
IF USER_ID('hadr_user') IS NULL CREATE USER hadr_user FOR LOGIN hadr_login;
IF CERT_ID('${p}_cert') IS NULL
    CREATE CERTIFICATE ${p}_cert AUTHORIZATION hadr_user FROM FILE = '/opt/dbops/shared/${p}_cert.cer';"
done

# 3. Each node: endpoint authenticated with its own certificate.
for n in "${NODES[@]}"; do
  echo "[ha] $n: mirroring endpoint on 5022"
  q "$n" "
IF NOT EXISTS (SELECT 1 FROM sys.database_mirroring_endpoints WHERE name = 'hadr_endpoint')
    CREATE ENDPOINT hadr_endpoint AS TCP (LISTENER_PORT = 5022, LISTENER_IP = ALL)
    FOR DATABASE_MIRRORING (ROLE = ALL, AUTHENTICATION = CERTIFICATE ${n}_cert, ENCRYPTION = REQUIRED ALGORITHM AES);
ALTER ENDPOINT hadr_endpoint STATE = STARTED;
GRANT CONNECT ON ENDPOINT::hadr_endpoint TO hadr_login;"
done

# 4. Network check: each node must reach the other's endpoint port.
for n in "${NODES[@]}"; do
  p=$(peer_of "$n")
  for i in $(seq 1 15); do
    if docker exec "dbops-$n" bash -c "timeout 3 bash -c '</dev/tcp/$p/5022'" 2>/dev/null; then
      echo "[ha] $n -> $p:5022 reachable"; break
    fi
    [ "$i" -eq 15 ] && { echo "[ha] $n cannot reach $p:5022"; false; }
    sleep 2
  done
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

# 5. Join with retries: a failed JOIN is rolled back, so retrying is safe.
echo "[ha] sql2: join ag1"
for i in $(seq 1 5); do
  if q sql2 "
IF NOT EXISTS (SELECT 1 FROM sys.availability_groups WHERE name = 'ag1')
    ALTER AVAILABILITY GROUP ag1 JOIN WITH (CLUSTER_TYPE = NONE);"; then
    break
  fi
  [ "$i" -eq 5 ] && { echo "[ha] join failed 5 times"; false; }
  if ! q sql2 "SELECT 1" >/dev/null 2>&1; then
    echo "[ha] sql2 no longer accepts logins after the failed join (server hang); not retrying"
    docker exec dbops-sql2 tail -n 30 /var/opt/mssql/log/errorlog || true
    false
  fi
  echo "[ha] join attempt $i failed, retrying in 10s"
  sleep 10
done
q sql2 "ALTER AVAILABILITY GROUP ag1 GRANT CREATE ANY DATABASE;"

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
state=NOT_JOINED
for i in $(seq 1 60); do
  state=$(q sql2 "SET NOCOUNT ON; SELECT ISNULL((SELECT synchronization_state_desc FROM sys.dm_hadr_database_replica_states
                  WHERE is_local = 1 AND database_id = DB_ID('HADemo')), 'NOT_JOINED')" | tr -d '[:space:]')
  [ "$state" = "SYNCHRONIZED" ] && break
  [ "$i" -eq 60 ] && { echo "[ha] sql2 never synchronized: state=$state"; false; }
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
