#!/usr/bin/env bash
# Daily backup routine: full backup with CHECKSUM, verify it can be restored, check backup age.
#   ./scripts/backup_check.sh [--checkdb] [--max-age-hours 24]
# Exit code 0 = healthy, 1 = problem (so cron/CI can alert on it).
set -euo pipefail

DB=${APP_DB:-HotelBooking}
SA=${MSSQL_SA_PASSWORD:-DbOps!Passw0rd}
CONTAINER=${CONTAINER:-dbops-mssql}
MAX_AGE_HOURS=24
CHECKDB=0
while [[ $# -gt 0 ]]; do
  case $1 in
    --checkdb) CHECKDB=1 ;;
    --max-age-hours) MAX_AGE_HOURS=$2; shift ;;
    *) echo "unknown option $1"; exit 2 ;;
  esac
  shift
done

sqlcmd() { docker exec "$CONTAINER" /opt/mssql-tools18/bin/sqlcmd -C -S localhost -U sa -P "$SA" -b -h -1 -W "$@"; }

FILE="/var/opt/mssql/backup/${DB}_$(date +%Y%m%d_%H%M%S).bak"
echo "[backup] full backup -> $FILE"
sqlcmd -Q "SET NOCOUNT ON; BACKUP DATABASE [$DB] TO DISK = N'$FILE' WITH COMPRESSION, CHECKSUM, INIT, STATS = 25"

echo "[backup] RESTORE VERIFYONLY"
sqlcmd -Q "RESTORE VERIFYONLY FROM DISK = N'$FILE' WITH CHECKSUM"

AGE=$(sqlcmd -Q "SET NOCOUNT ON; SELECT ISNULL(DATEDIFF(HOUR, MAX(backup_finish_date), GETDATE()), 9999)
  FROM msdb.dbo.backupset WHERE database_name = N'$DB' AND type = 'D'" | tr -d '[:space:]')
echo "[backup] last full backup age: ${AGE}h (limit ${MAX_AGE_HOURS}h)"

if [[ $CHECKDB -eq 1 ]]; then
  echo "[backup] DBCC CHECKDB"
  sqlcmd -Q "DBCC CHECKDB ([$DB]) WITH NO_INFOMSGS, PHYSICAL_ONLY"
fi

# Keep the 7 newest backups.
docker exec "$CONTAINER" bash -c "ls -1t /var/opt/mssql/backup/${DB}_*.bak | tail -n +8 | xargs -r rm -f"

if (( AGE > MAX_AGE_HOURS )); then
  echo "[backup] FAIL: newest full backup is older than ${MAX_AGE_HOURS}h"; exit 1
fi
echo "[backup] OK"
