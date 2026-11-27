<#
.SYNOPSIS
    Takes a full backup with CHECKSUM, verifies it with RESTORE VERIFYONLY, checks backup age,
    optionally runs DBCC CHECKDB, and keeps the newest N backup files.
    Returns a result object and exits 1 on failure so Task Scheduler / CI can alert.
.EXAMPLE
    .\automation\Test-DbBackupHealth.ps1 -CheckDb -MaxAgeHours 24
#>
[CmdletBinding()]
param(
    [string]$Database = 'HotelBooking',
    [string]$Container = 'dbops-mssql',
    [int]$MaxAgeHours = 24,
    [int]$KeepFiles = 7,
    [switch]$CheckDb
)

$ErrorActionPreference = 'Stop'
$sa = if ($env:MSSQL_SA_PASSWORD) { $env:MSSQL_SA_PASSWORD } else { 'DbOps!Passw0rd' }

function Invoke-Sql([string]$Query) {
    $out = & docker exec $Container /opt/mssql-tools18/bin/sqlcmd -C -S localhost -U sa -P $sa -b -h -1 -W -Q $Query
    if ($LASTEXITCODE -ne 0) { throw "sqlcmd failed: $Query`n$out" }
    return $out
}

$result = [ordered]@{ Database = $Database; BackupFile = $null; Verified = $false; AgeHours = $null; CheckDb = 'skipped'; Healthy = $false }
try {
    $file = "/var/opt/mssql/backup/{0}_{1:yyyyMMdd_HHmmss}.bak" -f $Database, (Get-Date)
    Write-Host "[backup] full backup -> $file"
    Invoke-Sql "BACKUP DATABASE [$Database] TO DISK = N'$file' WITH COMPRESSION, CHECKSUM, INIT" | Out-Null
    $result.BackupFile = $file

    Invoke-Sql "RESTORE VERIFYONLY FROM DISK = N'$file' WITH CHECKSUM" | Out-Null
    $result.Verified = $true

    $age = Invoke-Sql ("SET NOCOUNT ON; SELECT ISNULL(DATEDIFF(HOUR, MAX(backup_finish_date), GETDATE()), 9999) " +
                       "FROM msdb.dbo.backupset WHERE database_name = N'$Database' AND type = 'D'")
    $result.AgeHours = [int](($age | Where-Object { $_ -match '^\d+$' }) | Select-Object -First 1)

    if ($CheckDb) {
        Invoke-Sql "DBCC CHECKDB ([$Database]) WITH NO_INFOMSGS, PHYSICAL_ONLY" | Out-Null
        $result.CheckDb = 'passed'
    }

    & docker exec $Container bash -c "ls -1t /var/opt/mssql/backup/${Database}_*.bak | tail -n +$($KeepFiles + 1) | xargs -r rm -f"
    $result.Healthy = $result.Verified -and $result.AgeHours -le $MaxAgeHours
}
catch {
    Write-Error $_ -ErrorAction Continue
}

[pscustomobject]$result | Format-List
if (-not $result.Healthy) { exit 1 }
