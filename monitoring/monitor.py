"""Monitoring loop: sample DMVs -> detect anomalies -> store samples -> alert.

Run:  python -m monitoring.monitor
Env:  MSSQL_HOST, MSSQL_SA_PASSWORD, SAMPLE_INTERVAL_SEC (default 5),
      ZSCORE_THRESHOLD (default 3), ALERT_WEBHOOK_URL (optional, gets a JSON POST per anomaly)
"""
from __future__ import annotations

import json
import logging
import os
import time
import urllib.request
from datetime import datetime, timezone

from monitoring.anomaly import AnomalyDetector, Detection
from monitoring.collector import Collector
from monitoring.db import connect

log = logging.getLogger("dbops.monitor")

SCHEMA_SQL = """
IF OBJECT_ID('dbo.metric_samples') IS NULL
BEGIN
    CREATE TABLE dbo.metric_samples (
        sample_id BIGINT IDENTITY(1,1) CONSTRAINT pk_metric_samples PRIMARY KEY,
        sampled_at DATETIME2(0) NOT NULL,
        metric VARCHAR(64) NOT NULL,
        value FLOAT NOT NULL,
        baseline_mean FLOAT NULL,
        zscore FLOAT NULL,
        is_anomaly BIT NOT NULL
    );
    CREATE INDEX ix_metric_samples_metric_time ON dbo.metric_samples (metric, sampled_at) INCLUDE (value, is_anomaly);
END
"""

HISTORY_SQL = """
SELECT value FROM (
    SELECT TOP (%d) value, sampled_at FROM dbo.metric_samples
    WHERE metric = %s AND is_anomaly = 0 ORDER BY sampled_at DESC
) AS h ORDER BY sampled_at
"""

RETENTION_SQL = "DELETE FROM dbo.metric_samples WHERE sampled_at < DATEADD(DAY, -7, SYSUTCDATETIME())"


def send_alert(metric: str, d: Detection, webhook: str | None) -> None:
    msg = (f"ANOMALY {metric}={d.value:.1f} (baseline {d.mean:.1f} +/- {d.std:.1f}, z={d.zscore:+.1f})")
    log.warning(msg)
    if webhook:
        body = json.dumps({"text": msg, "metric": metric, "value": d.value, "zscore": d.zscore}).encode()
        req = urllib.request.Request(webhook, data=body, headers={"Content-Type": "application/json"})
        try:
            urllib.request.urlopen(req, timeout=5)
        except Exception as exc:  # alerting must never stop monitoring
            log.error("webhook failed: %s", exc)


def run() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    interval = float(os.getenv("SAMPLE_INTERVAL_SEC", "5"))
    threshold = float(os.getenv("ZSCORE_THRESHOLD", "3"))
    webhook = os.getenv("ALERT_WEBHOOK_URL")

    source = connect("master")
    store = connect("DBAMonitor")
    store.cursor().execute(SCHEMA_SQL)

    collector = Collector(source)
    detector = AnomalyDetector(threshold=threshold)
    warmed: set[str] = set()
    log.info("monitoring every %.0fs, z-score threshold %.1f", interval, threshold)

    tick = 0
    while True:
        started = time.monotonic()
        try:
            metrics = collector.collect()
            now = datetime.now(timezone.utc).replace(tzinfo=None, microsecond=0)
            cur = store.cursor()
            for metric, value in metrics.items():
                if metric not in warmed:  # restore the baseline from stored history after a restart
                    cur.execute(HISTORY_SQL % (detector.model(metric).window, "%s"), (metric,))
                    detector.model(metric).warm_up(r[0] for r in cur.fetchall())
                    warmed.add(metric)
                d = detector.update(metric, value)
                cur.execute(
                    "INSERT INTO dbo.metric_samples (sampled_at, metric, value, baseline_mean, zscore, is_anomaly)"
                    " VALUES (%s, %s, %s, %s, %s, %s)",
                    (now, metric, value, d.mean, d.zscore, int(d.is_anomaly)),
                )
                if d.is_anomaly:
                    send_alert(metric, d, webhook)
            tick += 1
            if tick % 720 == 0:
                cur.execute(RETENTION_SQL)
            log.info(" ".join(f"{k}={v:.1f}" for k, v in sorted(metrics.items())))
        except Exception as exc:
            log.error("sample failed: %s", exc)
            try:
                source, store = connect("master"), connect("DBAMonitor")
                collector.conn = source
            except Exception:
                pass
        time.sleep(max(0.0, interval - (time.monotonic() - started)))


if __name__ == "__main__":
    run()
