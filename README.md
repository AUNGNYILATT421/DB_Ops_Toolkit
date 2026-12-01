# DB-Ops Toolkit

A hands-on database infrastructure project: developer-ready database containers, versioned migrations
with CI/CD, query performance tuning, DMV-based monitoring with anomaly detection, backup automation,
and a 2-node SQL Server Always On Availability Group.

Built around a hotel-booking schema on **Microsoft SQL Server 2022**, with matching **PostgreSQL** and
**MongoDB** images.

| Area | What is here | Where |
| --- | --- | --- |
| Database design | 8-table 3NF schema, ER diagram, constraints, stored procedures | [docs/er_diagram.md](docs/er_diagram.md), [db/mssql/migrations](db/mssql/migrations) |
| Docker images | SQL Server, PostgreSQL, MongoDB images with health checks; one `docker compose up` | [docker/](docker), [docker-compose.yml](docker-compose.yml) |
| CI/CD | GitHub Actions: lint T-SQL, unit tests, Flyway migrate on a fresh SQL Server, schema tests, benchmark, staging deploy | [.github/workflows/db-ci.yml](.github/workflows/db-ci.yml) |
| Query tuning | Before/after benchmark with covering indexes and a SARGable rewrite | [tuning/](tuning) |
| Monitoring | Python service reading DMVs, rolling z-score anomaly detection, alerts, Streamlit dashboard | [monitoring/](monitoring) |
| Automation | One-command install and backup health checks in PowerShell and Bash | [automation/](automation), [scripts/](scripts) |
| High availability | 2-node Always On AG (CLUSTER_TYPE = NONE), automatic seeding, manual failover | [ha/](ha) |
| Kubernetes | StatefulSet + Service for SQL Server, Flyway migration Job | [k8s/](k8s) |

## Quick start

Requirements: Docker Desktop with 4 GB+ RAM. SQL Server images are amd64-only; on Apple Silicon Docker runs them under emulation.

```bash
./scripts/setup.sh                    # macOS / Linux: build, start, migrate, test, seed (1.5M bookings)
BOOKINGS=100000 ./scripts/setup.sh    # smaller and faster
```

```powershell
.\automation\Install-DbOpsToolkit.ps1             # Windows
.\automation\Install-DbOpsToolkit.ps1 -Bookings 100000
```

| Engine | Connection |
| --- | --- |
| SQL Server | `localhost,1433`, user `sa`, database `HotelBooking` |
| PostgreSQL | `postgres://dbops:dbops@localhost:5433/hotel_booking` |
| MongoDB | `mongodb://localhost:27017/hotel_booking` |

Passwords come from `.env` (see `.env.example`).

## Migrations and CI/CD

Schema changes are versioned SQL files applied by [Flyway](https://flywaydb.org): `V1__create_core_schema.sql`,
`V2__reference_data.sql`, `V3__booking_procedures.sql`, `V4__performance_indexes.sql`.
To change the schema, add a new `V5__...sql`; never edit an applied file (Flyway checksums catch that).

Each push and pull request runs [db-ci.yml](.github/workflows/db-ci.yml):

1. `sqlfluff` lints the T-SQL; `pytest` tests the anomaly detector; `shellcheck` and PSScriptAnalyzer lint the scripts.
2. A fresh SQL Server container starts and Flyway applies every migration.
3. Flyway runs again and must report "up to date" (migrations are repeatable).
4. [tests/sql/test_schema.sql](tests/sql/test_schema.sql) checks tables, trusted foreign keys, indexes, and that `usp_create_booking` rejects a double booking.
5. A small dataset is seeded and the benchmark runs; results are uploaded as a build artifact.
6. On `main`, Flyway deploys to staging when staging secrets are configured.

## Query performance tuning

Report: revenue per hotel for one city in one month (joins `bookings` → `rooms` → `hotels`).
Measured on the seeded dataset (10K hotels, 100K rooms, 200K customers, 1.5M bookings, 1.38M payments; 3.19M rows), warm cache, average of 5 runs, SQL Server 2022 on Docker Desktop (Apple Silicon, amd64 emulation):

| Scenario | Avg time | Avg logical reads | Speed-up |
| --- | --- | --- | --- |
| 1. Original query, no tuning indexes | 843.2 ms | 14,302 | 1.0x |
| 2. Original query + tuning indexes | 16.8 ms | 899 | 50x |
| 3. SARGable rewrite + tuning indexes | 10.9 ms | 882 | 77x |

What changed:
- **Covering index** `ix_bookings_room_checkin (room_id, check_in) INCLUDE (check_out, booking_status, total_amount)` lets SQL Server seek bookings per room instead of scanning the whole table, with no key lookups.
- **SARGable rewrite**: `YEAR(check_in) = 2026 AND MONTH(check_in) = 3` hides the column inside functions, so the index cannot seek on the date. `check_in >= '2026-03-01' AND check_in < '2026-04-01'` can.
- `ix_hotels_city` and `ix_rooms_hotel` turn the city → hotels → rooms path into index seeks.

Reproduce: `docker exec dbops-mssql /opt/mssql-tools18/bin/sqlcmd -C -U sa -P "$MSSQL_SA_PASSWORD" -d HotelBooking -v RUNS=5 -i /opt/dbops/tuning/benchmark.sql`

## Monitoring and anomaly detection

[monitoring/monitor.py](monitoring/monitor.py) samples SQL Server every 5 s from DMVs:

| Metric | Source |
| --- | --- |
| `batch_requests_per_sec` | `sys.dm_os_performance_counters` (delta of a cumulative counter) |
| `active_requests`, `blocked_sessions` | `sys.dm_exec_requests` |
| `user_connections`, `page_life_expectancy` | `sys.dm_os_performance_counters` |
| `cpu_percent` | `sys.dm_os_ring_buffers` (scheduler monitor) |
| `db_size_mb` (capacity) | `sys.master_files` |

Each metric has a rolling z-score model ([anomaly.py](monitoring/anomaly.py)): a sample more than 3 standard deviations from the last 60 normal samples is an anomaly. Anomalies stay out of the baseline, and a per-metric floor stops flat metrics (0 blocked sessions) from alerting on tiny changes. Samples go to the `DBAMonitor` database; anomalies are logged and optionally POSTed to `ALERT_WEBHOOK_URL`.

```bash
docker compose --profile monitoring up -d --build        # monitor + dashboard at http://localhost:8501
python -m monitoring.load_generator --mode traffic --threads 8 --seconds 60   # traffic spike
python -m monitoring.load_generator --mode blocking --threads 4 --seconds 30  # lock blocking
```

Tested locally (2 s sampling, 12-sample warm-up):

| Simulated event | Detected as |
| --- | --- |
| 8 threads running room searches (~2,400/s) | `batch_requests_per_sec` up to 3,139/s vs a baseline of ~9/s (z up to +626), `user_connections` 6 → 14, `active_requests` 0 → 5 |
| 5 sessions waiting on one row lock for 15 s | `blocked_sessions` = 5 (z = +10) on every sample during the block |

## Backups

```bash
./scripts/backup_check.sh --checkdb             # Bash
.\automation\Test-DbBackupHealth.ps1 -CheckDb   # PowerShell
```

Full backup with `COMPRESSION, CHECKSUM` → `RESTORE VERIFYONLY` → checks the newest full backup in `msdb` is under 24 h old → optional `DBCC CHECKDB` → keeps the 7 newest files. Exits 1 on any problem so a scheduler can alert.

## High availability (Always On Availability Group)

```bash
docker compose down                               # free memory first on small machines
docker compose -f ha/docker-compose.ha.yml up -d
./ha/setup_ag.sh                                  # certificates, endpoints, AG, seeding, verification
./ha/failover.sh sql2                             # planned manual failover
```

`setup_ag.sh` gives each node its own certificate and makes each trust the other's (mapped to `hadr_login`), opens encrypted mirroring endpoints on port 5022, checks both nodes can reach each other, creates `ag1` with synchronous commit and automatic seeding, adds the `HADemo` database, waits for `SYNCHRONIZED`, then writes on the primary and reads the row on the secondary.

**Status:** the scripts follow Microsoft's steps for a clusterless AG on Linux. Locally (Apple Silicon, amd64
emulation) `sql1` creates the AG, but `sql2` hangs on `ALTER AVAILABILITY GROUP ag1 JOIN`. The
`availability-group` CI job runs the full setup and a failover round trip on a native amd64 GitHub runner;
treat HA as unverified until that job passes.

## Kubernetes

```bash
kubectl create namespace dbops
kubectl -n dbops create secret generic mssql-secret --from-literal=MSSQL_SA_PASSWORD='...'
kubectl -n dbops apply -f k8s/mssql.yaml
kubectl -n dbops create configmap flyway-migrations --from-file=db/mssql/migrations/
kubectl -n dbops apply -f k8s/flyway-job.yaml
```

## Project layout

```
db/mssql/migrations   Flyway migrations (T-SQL)
db/mssql/seed         set-based data generator
db/postgres, db/mongo PostgreSQL schema + seed, MongoDB collections + validation
docker/               Dockerfiles, entrypoint, health check
tuning/               benchmark.sql
monitoring/           collector, anomaly detector, monitor loop, dashboard, load generator
automation/, scripts/ PowerShell and Bash automation
ha/                   Always On AG compose file, setup and failover scripts
k8s/                  Kubernetes manifests
tests/                SQL tests and pytest unit tests
```
