"""Streamlit dashboard: metric history with anomalies, plus live top queries by CPU.

Run:  streamlit run monitoring/dashboard.py
"""
import os
import sys

import altair as alt
import pandas as pd
import streamlit as st

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from monitoring.db import connect  # noqa: E402

TOP_QUERIES_SQL = """
SELECT TOP (10)
    DB_NAME(t.dbid) AS database_name,
    qs.execution_count,
    CAST(qs.total_worker_time / 1000.0 AS DECIMAL(18,1)) AS total_cpu_ms,
    CAST(qs.total_worker_time / 1000.0 / qs.execution_count AS DECIMAL(18,2)) AS avg_cpu_ms,
    qs.total_logical_reads / qs.execution_count AS avg_logical_reads,
    LEFT(SUBSTRING(t.text, qs.statement_start_offset / 2 + 1,
        (CASE qs.statement_end_offset WHEN -1 THEN DATALENGTH(t.text) ELSE qs.statement_end_offset END
         - qs.statement_start_offset) / 2 + 1), 300) AS statement
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS t
WHERE t.dbid = DB_ID('HotelBooking')
ORDER BY qs.total_worker_time DESC
"""

st.set_page_config(page_title="DB-Ops Monitor", layout="wide")
st.title("SQL Server health monitor")

minutes = st.sidebar.slider("Window (minutes)", 5, 240, 30)
if st.sidebar.button("Refresh"):
    st.rerun()


@st.cache_data(ttl=5)
def load_samples(window_min: int) -> pd.DataFrame:
    conn = connect("DBAMonitor")
    df = pd.read_sql(
        "SELECT sampled_at, metric, value, baseline_mean, zscore, is_anomaly FROM dbo.metric_samples "
        "WHERE sampled_at >= DATEADD(MINUTE, -%d, SYSUTCDATETIME()) ORDER BY sampled_at" % window_min,
        conn,
    )
    conn.close()
    return df


@st.cache_data(ttl=10)
def load_top_queries() -> pd.DataFrame:
    conn = connect("master")
    df = pd.read_sql(TOP_QUERIES_SQL, conn)
    conn.close()
    return df


df = load_samples(minutes)
if df.empty:
    st.info("No samples yet. Start the monitor: python -m monitoring.monitor")
    st.stop()

df["is_anomaly"] = df["is_anomaly"].astype(bool)
anomalies = df[df["is_anomaly"]]
latest = df.sort_values("sampled_at").groupby("metric").tail(1).set_index("metric")["value"]

cols = st.columns(4)
for col, (label, key) in zip(cols, [("Batch req/s", "batch_requests_per_sec"), ("Active requests", "active_requests"),
                                     ("Blocked sessions", "blocked_sessions"), ("Anomalies in window", None)]):
    col.metric(label, f"{len(anomalies)}" if key is None else f"{latest.get(key, float('nan')):.0f}")

for metric in sorted(df["metric"].unique()):
    m = df[df["metric"] == metric]
    base = alt.Chart(m).encode(x=alt.X("sampled_at:T", title=None))
    line = base.mark_line().encode(y=alt.Y("value:Q", title=metric))
    points = base.transform_filter("datum.is_anomaly").mark_point(color="red", size=80, filled=True).encode(y="value:Q")
    st.altair_chart((line + points).properties(height=180), width="stretch")

st.subheader("Recent anomalies")
st.dataframe(anomalies.sort_values("sampled_at", ascending=False).head(50), width="stretch")

st.subheader("Top 10 queries by total CPU (live from sys.dm_exec_query_stats)")
st.dataframe(load_top_queries(), width="stretch")
