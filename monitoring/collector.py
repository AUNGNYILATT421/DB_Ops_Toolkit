"""Reads health metrics from SQL Server Dynamic Management Views (DMVs)."""
from __future__ import annotations

import time
from typing import Dict, Optional

PERF_COUNTERS_SQL = """
SELECT RTRIM(counter_name), cntr_value
FROM sys.dm_os_performance_counters
WHERE (object_name LIKE '%SQL Statistics%' AND counter_name = 'Batch Requests/sec')
   OR (object_name LIKE '%General Statistics%' AND counter_name = 'User Connections')
   OR (object_name LIKE '%Buffer Manager%' AND counter_name = 'Page life expectancy')
"""

REQUESTS_SQL = """
SELECT
    COUNT(*) AS active_requests,
    SUM(CASE WHEN r.blocking_session_id <> 0 THEN 1 ELSE 0 END) AS blocked_sessions
FROM sys.dm_exec_requests AS r
JOIN sys.dm_exec_sessions AS s ON s.session_id = r.session_id
WHERE s.is_user_process = 1 AND r.session_id <> @@SPID
"""

# SQL Server process CPU from the scheduler-monitor ring buffer (sampled about once a minute by SQL Server).
CPU_SQL = """
SELECT TOP (1)
    record.value('(./Record/SchedulerMonitorEvent/SystemHealth/ProcessUtilization)[1]', 'int')
FROM (
    SELECT CONVERT(xml, record) AS record, [timestamp]
    FROM sys.dm_os_ring_buffers
    WHERE ring_buffer_type = N'RING_BUFFER_SCHEDULER_MONITOR' AND record LIKE N'%<SystemHealth>%'
) AS rb
ORDER BY [timestamp] DESC
"""

DB_SIZE_SQL = """
SELECT CAST(SUM(CAST(size AS BIGINT)) * 8 / 1024.0 AS FLOAT)
FROM sys.master_files WHERE database_id = DB_ID(%s)
"""


class Collector:
    def __init__(self, conn, app_db: str = "HotelBooking"):
        self.conn = conn
        self.app_db = app_db
        self._last_batches: Optional[int] = None
        self._last_ts: Optional[float] = None

    def _scalar(self, sql: str, params=None):
        cur = self.conn.cursor()
        cur.execute(sql, params)
        row = cur.fetchone()
        return row[0] if row else None

    def collect(self) -> Dict[str, float]:
        metrics: Dict[str, float] = {}
        cur = self.conn.cursor()

        cur.execute(PERF_COUNTERS_SQL)
        counters = {name: value for name, value in cur.fetchall()}
        now = time.monotonic()
        batches = counters.get("Batch Requests/sec")
        # This counter is cumulative; the rate is the delta between two samples.
        if batches is not None and self._last_batches is not None:
            elapsed = max(now - self._last_ts, 1e-6)
            metrics["batch_requests_per_sec"] = max(batches - self._last_batches, 0) / elapsed
        self._last_batches, self._last_ts = batches, now
        if "User Connections" in counters:
            metrics["user_connections"] = float(counters["User Connections"])
        if "Page life expectancy" in counters:
            metrics["page_life_expectancy"] = float(counters["Page life expectancy"])

        cur.execute(REQUESTS_SQL)
        active, blocked = cur.fetchone()
        metrics["active_requests"] = float(active or 0)
        metrics["blocked_sessions"] = float(blocked or 0)

        try:
            cpu = self._scalar(CPU_SQL)
            if cpu is not None:
                metrics["cpu_percent"] = float(cpu)
        except Exception:  # ring buffer not available on every edition/platform
            pass

        size = self._scalar(DB_SIZE_SQL, (self.app_db,))
        if size is not None:
            metrics["db_size_mb"] = float(size)

        return metrics
