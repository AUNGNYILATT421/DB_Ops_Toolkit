<#
.SYNOPSIS
    One-command install on Windows: checks prerequisites, builds images, starts databases,
    applies Flyway migrations, runs schema tests and seeds data.
.EXAMPLE
    .\automation\Install-DbOpsToolkit.ps1
    .\automation\Install-DbOpsToolkit.ps1 -Bookings 100000
    .\automation\Install-DbOpsToolkit.ps1 -NoSeed
#>
[CmdletBinding()]
param(
    [int]$Hotels = 10000,
    [int]$Customers = 200000,
    [int]$Bookings = 1500000,
    [switch]$NoSeed,
    [int]$HealthTimeoutSec = 300
)

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)
$sa = if ($env:MSSQL_SA_PASSWORD) { $env:MSSQL_SA_PASSWORD } else { 'DbOps!Passw0rd' }

function Write-Step([string]$Message) { Write-Host "[install] $Message" -ForegroundColor Cyan }

function Invoke-Sql {
    param([string[]]$Arguments)
    & docker exec dbops-mssql /opt/mssql-tools18/bin/sqlcmd -C -S localhost -U sa -P $sa -b @Arguments
    if ($LASTEXITCODE -ne 0) { throw "sqlcmd failed: $($Arguments -join ' ')" }
}

# 1. Prerequisites
Write-Step 'checking prerequisites'
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { throw 'Docker is not installed. Install Docker Desktop first.' }
& docker info *> $null
if ($LASTEXITCODE -ne 0) { throw 'Docker daemon is not running. Start Docker Desktop.' }
$memGb = [math]::Round((& docker info --format '{{.MemTotal}}') / 1GB, 1)
if ($memGb -lt 4) { Write-Warning "Docker has $memGb GB RAM; SQL Server needs at least 2 GB, 4 GB+ recommended." }

# 2. Start databases
Write-Step 'building images and starting SQL Server, PostgreSQL, MongoDB'
& docker compose up -d --build mssql postgres mongo
if ($LASTEXITCODE -ne 0) { throw 'docker compose up failed' }

# 3. Wait for health
Write-Step 'waiting for SQL Server health check'
$deadline = (Get-Date).AddSeconds($HealthTimeoutSec)
do {
    Start-Sleep -Seconds 5
    $status = & docker inspect -f '{{.State.Health.Status}}' dbops-mssql
    Write-Verbose "health: $status"
} until ($status -eq 'healthy' -or (Get-Date) -gt $deadline)
if ($status -ne 'healthy') { throw "SQL Server not healthy after $HealthTimeoutSec s. Run: docker logs dbops-mssql" }

# 4. Migrations + tests
Write-Step 'applying Flyway migrations'
& docker compose run --rm flyway
if ($LASTEXITCODE -ne 0) { throw 'Flyway migration failed' }

Write-Step 'running schema tests'
Invoke-Sql @('-d', 'HotelBooking', '-i', '/opt/dbops/tests/test_schema.sql')

# 5. Seed
if (-not $NoSeed) {
    Write-Step "seeding: hotels=$Hotels customers=$Customers bookings=$Bookings"
    Invoke-Sql @('-d', 'HotelBooking', '-v', "HOTELS=$Hotels", "CUSTOMERS=$Customers", "BOOKINGS=$Bookings",
                 '-i', '/opt/dbops/seed/seed_data.sql')
}

Write-Step 'done'
[pscustomobject]@{
    SqlServer  = 'localhost,1433 (sa)'
    PostgreSQL = 'postgres://dbops@localhost:5433/hotel_booking'
    MongoDB    = 'mongodb://localhost:27017/hotel_booking'
} | Format-List
