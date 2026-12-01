#!/usr/bin/env bash
# Planned manual failover for a CLUSTER_TYPE = NONE availability group (no data loss when SYNCHRONIZED).
#   ./ha/failover.sh sql2     # make sql2 the primary
set -euo pipefail

TARGET=${1:?usage: failover.sh <sql1|sql2>}
case "$TARGET" in sql1|sql2) ;; *) echo "target must be sql1 or sql2"; exit 2 ;; esac
SA=${MSSQL_SA_PASSWORD:-DbOps!Passw0rd}
q() { docker exec "dbops-$1" bash -c 'if [ -x /opt/mssql-tools18/bin/sqlcmd ]; then exec /opt/mssql-tools18/bin/sqlcmd -C "$@"; else exec /opt/mssql-tools/bin/sqlcmd "$@"; fi' _ -S localhost -U sa -P "$SA" -b -h -1 -W -Q "$2"; }
role() { # local role of a node: PRIMARY, SECONDARY or RESOLVING
  q "$1" "SET NOCOUNT ON; SELECT ISNULL((SELECT role_desc FROM sys.dm_hadr_availability_replica_states WHERE is_local = 1), 'NONE')" | tr -d '[:space:]'
}

# Ask each node for its own role instead of trusting one node's view of the group.
if [ "$(role sql1)" = PRIMARY ]; then PRIMARY=sql1; elif [ "$(role sql2)" = PRIMARY ]; then PRIMARY=sql2; else
  echo "[failover] ABORT: no node reports the PRIMARY role"; exit 1
fi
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

# 3. Resume data movement on the new secondary (it is suspended after a forced failover).
sleep 3
q "$PRIMARY" "ALTER DATABASE HADemo SET HADR RESUME;"

# 4. Verify: target reports PRIMARY and accepts writes.
[ "$(role "$TARGET")" = PRIMARY ] || { echo "[failover] FAIL: $TARGET is not PRIMARY"; exit 1; }
q "$TARGET" "SET NOCOUNT ON; INSERT INTO HADemo.dbo.heartbeat DEFAULT VALUES;
             SELECT CONCAT('[failover] primary is now ', @@SERVERNAME, ', write ok (row ', MAX(id), ')') FROM HADemo.dbo.heartbeat"
