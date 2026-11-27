"""Rolling z-score anomaly detection for database metrics.

Each metric keeps a sliding window of recent "normal" samples. A new sample is an
anomaly when it sits more than `threshold` standard deviations from the window mean.
Anomalies are kept out of the baseline so one spike does not hide the next one.
"""
from __future__ import annotations

import math
from collections import deque
from dataclasses import dataclass
from typing import Deque, Dict, Iterable, Optional


@dataclass(frozen=True)
class Detection:
    value: float
    mean: Optional[float]
    std: Optional[float]
    zscore: Optional[float]
    is_anomaly: bool


class RollingZScore:
    def __init__(self, window: int = 60, threshold: float = 3.0, min_samples: int = 12, std_floor: float = 1.0):
        if window < 2 or min_samples < 2 or min_samples > window:
            raise ValueError("need 2 <= min_samples <= window")
        self.window = window
        self.threshold = threshold
        self.min_samples = min_samples
        # A flat metric (e.g. always 0 blocked sessions) has std 0; the floor stops every tiny change
        # from becoming an infinite z-score. Set it to the smallest change that matters for the metric.
        self.std_floor = std_floor
        self._values: Deque[float] = deque(maxlen=window)

    def warm_up(self, history: Iterable[float]) -> None:
        for v in history:
            self._values.append(float(v))

    def update(self, value: float) -> Detection:
        value = float(value)
        n = len(self._values)
        if n < self.min_samples:
            self._values.append(value)
            return Detection(value, None, None, None, False)

        mean = sum(self._values) / n
        std = math.sqrt(sum((v - mean) ** 2 for v in self._values) / (n - 1))
        z = (value - mean) / max(std, self.std_floor)
        is_anomaly = abs(z) > self.threshold
        if not is_anomaly:
            self._values.append(value)
        return Detection(value, mean, std, z, is_anomaly)


# Per-metric settings: std_floor = smallest change worth caring about for that metric.
DEFAULT_METRIC_CONFIG: Dict[str, dict] = {
    "batch_requests_per_sec": {"std_floor": 5.0},
    "active_requests": {"std_floor": 1.0},
    "blocked_sessions": {"std_floor": 0.5},
    "user_connections": {"std_floor": 2.0},
    "cpu_percent": {"std_floor": 5.0},
    "page_life_expectancy": {"std_floor": 30.0},
    "db_size_mb": {"std_floor": 50.0},
}


class AnomalyDetector:
    """Holds one RollingZScore per metric."""

    def __init__(self, window: int = 60, threshold: float = 3.0, min_samples: int = 12,
                 metric_config: Optional[Dict[str, dict]] = None):
        self._cfg = metric_config or DEFAULT_METRIC_CONFIG
        self._defaults = dict(window=window, threshold=threshold, min_samples=min_samples)
        self._models: Dict[str, RollingZScore] = {}

    def model(self, metric: str) -> RollingZScore:
        if metric not in self._models:
            params = {**self._defaults, **self._cfg.get(metric, {})}
            self._models[metric] = RollingZScore(**params)
        return self._models[metric]

    def update(self, metric: str, value: float) -> Detection:
        return self.model(metric).update(value)
