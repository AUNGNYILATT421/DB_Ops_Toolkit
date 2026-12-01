#!/usr/bin/env bash
# Planned manual failover for a CLUSTER_TYPE = NONE availability group (no data loss when SYNCHRONIZED).
#   ./ha/failover.sh sql2     # make sql2 the primary
set -euo pipefail

TARGET=${1:?usage: failover.sh <sql1|sql2>}
SA=${MSSQL_SA_PASSWORD:-DbOps!Passw0rd}
q() { docker exec "dbops-$1" /opt/mssql-tools18/bin/sqlcmd -C -S localhost -U sa -P "$SA" -b -h -1 -W -Q "$2"; }

PRIMARY=$(q sql1 "SET NOCOUNT ON; SELECT primary_replica FROM sys.dm_hadr_availability_group_states" | tr -d '[:space:]')
[ "$PRIMARY" = "$TARGET" ] && { echo "$TARGET is already primary"; exit 0; }
echo "[failover] current primary: $PRIMARY -> target: $TARGET"

# 1. Target must be fully synchronized, otherwise the failover would lose data.
#    Right after a previous failover it may still be catching up, so wait up to 60 s.
for i in $(seq 1 30); do
  STATE=$(q "$TARGET" "SET NOCOUNT ON; SELECT ISNULL(MIN(synchronization_state_desc), 'NONE') FROM sys.dm_hadr_database_replica_states WHERE is_local = 1" | tr -d '[:space:]')
  [ "$STATE" = "SYNCHRONIZED" ] && break
  [ "$i" -eq 30 ] && { echo "[failover] ABORT: $TARGET is $STATE"; exit 1; }
  sleep 2
done

# 2. Demote the old primary, then promote the target.
q "$PRIMARY" "ALTER AVAILABILITY GROUP ag1 SET (ROLE = SECONDARY);"
q "$TARGET" "ALTER AVAILABILITY GROUP ag1 FORCE_FAILOVER_ALLOW_DATA_LOSS;"
# 3. Resume data movement on the new secondary.
sleep 3
q "$PRIMARY" "ALTER DATABASE HADemo SET HADR RESUME;" || true

q "$TARGET" "SET NOCOUNT ON; SELECT CONCAT('primary is now ', primary_replica) FROM sys.dm_hadr_availability_group_states"
