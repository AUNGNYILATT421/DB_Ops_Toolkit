#!/bin/bash
# Starts SQL Server, waits until it accepts connections, then runs the one-time init script.
set -euo pipefail

if [ -x /opt/mssql-tools18/bin/sqlcmd ]; then
  SQLCMD="/opt/mssql-tools18/bin/sqlcmd -C"
else
  SQLCMD="/opt/mssql-tools/bin/sqlcmd"
fi
export SQLCMD

/opt/mssql/bin/sqlservr &
SQL_PID=$!

echo "[dbops] waiting for SQL Server to accept connections..."
for i in $(seq 1 90); do
  if $SQLCMD -S localhost -U sa -P "$MSSQL_SA_PASSWORD" -Q "SELECT 1" -b -o /dev/null 2>/dev/null; then
    echo "[dbops] SQL Server is up after ${i}s"
    break
  fi
  sleep 1
done

if [ "${SKIP_INIT:-0}" = "1" ]; then
  echo "[dbops] SKIP_INIT=1, skipping init.sql"
else
  echo "[dbops] running init.sql (idempotent)"
  $SQLCMD -S localhost -U sa -P "$MSSQL_SA_PASSWORD" -b \
    -v APP_DB="$APP_DB" APP_PASSWORD="${APP_PASSWORD:-$MSSQL_SA_PASSWORD}" \
    -i /opt/dbops/init.sql
fi
touch /tmp/dbops-ready
echo "[dbops] ready"

wait $SQL_PID
