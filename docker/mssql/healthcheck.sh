#!/bin/bash
# Healthy = init finished AND the app database is ONLINE.
[ -f /tmp/dbops-ready ] || exit 1
if [ -x /opt/mssql-tools18/bin/sqlcmd ]; then SQLCMD="/opt/mssql-tools18/bin/sqlcmd -C"; else SQLCMD="/opt/mssql-tools/bin/sqlcmd"; fi
STATE=$($SQLCMD -S localhost -U sa -P "$MSSQL_SA_PASSWORD" -h -1 -W -b \
  -Q "SET NOCOUNT ON; SELECT state_desc FROM sys.databases WHERE name = '${APP_DB:-HotelBooking}'" 2>/dev/null | tr -d '[:space:]')
[ "$STATE" = "ONLINE" ]
