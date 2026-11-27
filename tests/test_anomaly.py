import math
import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from monitoring.anomaly import AnomalyDetector, RollingZScore  # noqa: E402


def test_no_verdict_until_min_samples():
    m = RollingZScore(window=10, min_samples=5)
    for v in [10, 11, 9, 10]:
        d = m.update(v)
        assert d.zscore is None and not d.is_anomaly


def test_spike_is_flagged_and_normal_is_not():
    m = RollingZScore(window=30, min_samples=10, threshold=3, std_floor=0.1)
    for i in range(30):
        m.update(100 + (i % 5))  # steady 100-104
    assert not m.update(103).is_anomaly
    d = m.update(400)
    assert d.is_anomaly and d.zscore > 3


def test_drop_is_flagged():
    m = RollingZScore(window=30, min_samples=10, std_floor=0.1)
    for i in range(30):
        m.update(1000 + (i % 3) * 10)
    assert m.update(100).is_anomaly


def test_anomalies_do_not_pollute_baseline():
    m = RollingZScore(window=20, min_samples=10, std_floor=0.1)
    for i in range(20):
        m.update(50 + (i % 2))
    for _ in range(5):
        assert m.update(500).is_anomaly  # repeated spikes stay anomalous


def test_std_floor_handles_flat_metric():
    m = RollingZScore(window=20, min_samples=10, std_floor=0.5)
    for _ in range(20):
        m.update(0)  # e.g. blocked sessions always 0
    d = m.update(1)
    assert math.isfinite(d.zscore)
    assert not d.is_anomaly  # z = 2: one blocked session is not alarming
    assert m.update(5).is_anomaly  # z = 10: five blocked sessions is


def test_detector_keeps_metrics_separate():
    det = AnomalyDetector(window=20, min_samples=5, metric_config={})
    for _ in range(20):
        det.update("a", 10)
        det.update("b", 1000)
    assert det.update("a", 1000).is_anomaly
    assert not det.update("b", 1000).is_anomaly


def test_invalid_config():
    with pytest.raises(ValueError):
        RollingZScore(window=5, min_samples=10)
