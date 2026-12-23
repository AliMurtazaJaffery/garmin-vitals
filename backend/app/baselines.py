"""Personal baseline outlier detection for current Garmin readings.

Each latest reading is compared with the user's own trailing 90-day baseline
(excluding the reading day itself). The comparison uses robust statistics
(median + MAD, with IQR / SD fallbacks when MAD is zero) so past extreme days
do not distort the baseline.

A reading is flagged as an outlier only when it is both:

* at least 2.5 robust standard deviations away from the personal median, and
* outside the 2.5th-97.5th percentile of the baseline window.

Intraday accumulating metrics (steps, calories, stress, Body Battery, ...) are
never evaluated for the current calendar day: a partial day is not comparable
with completed historical days. Overnight / morning readings (sleep, HRV,
resting HR, readiness) remain eligible today.

Informational only — never a medical diagnosis.
"""

from __future__ import annotations

import bisect
import math
import statistics
from dataclasses import dataclass
from datetime import date, timedelta
from typing import Any, Callable

from . import db

BASELINE_WINDOW_DAYS = 90
MIN_BASELINE_SAMPLES = 14
OUTLIER_Z_THRESHOLD = 2.5
LOWER_PERCENTILE = 2.5
UPPER_PERCENTILE = 97.5
_MAD_SCALE = 1.4826


def _to_number(value: Any) -> float | None:
    """Return a finite float, or None for missing / non-numeric values."""
    if value is None or isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        number = float(value)
    elif isinstance(value, str):
        try:
            number = float(value.strip())
        except ValueError:
            return None
    else:
        return None
    return number if math.isfinite(number) else None


def _intensity_minutes(row: dict[str, Any]) -> float | None:
    """Active intensity minutes: moderate counts 1x, vigorous counts 2x."""
    moderate = _to_number(row.get("intensity_moderate_min"))
    vigorous = _to_number(row.get("intensity_vigorous_min"))
    if moderate is None and vigorous is None:
        return None
    return (moderate or 0.0) + 2.0 * (vigorous or 0.0)


@dataclass(frozen=True)
class MetricSpec:
    key: str
    label: str
    kind: str
    unit: str
    digits: int = 0
    column: str | None = None
    derive: Callable[[dict[str, Any]], float | None] | None = None
    direction: str = "neutral"  # lower_better | higher_better | neutral
    intraday: bool = False  # True when today's value is only a partial day

    def extract(self, row: dict[str, Any]) -> float | None:
        if self.derive is not None:
            return _to_number(self.derive(row))
        if self.column is None:
            return None
        return _to_number(row.get(self.column))


METRIC_SPECS: tuple[MetricSpec, ...] = (
    # Recovery & training
    MetricSpec("resting_hr", "Resting HR", "bpm", "bpm", 0,
               column="resting_hr", direction="lower_better"),
    MetricSpec("hrv_last_night_avg", "HRV last night", "ms", "ms", 1,
               column="hrv_last_night_avg", direction="higher_better"),
    MetricSpec("hrv_weekly_avg", "HRV weekly avg", "ms", "ms", 1,
               column="hrv_weekly_avg", direction="higher_better"),
    MetricSpec("body_battery_current", "Body Battery", "score", "/ 100", 0,
               column="body_battery_current", direction="higher_better", intraday=True),
    MetricSpec("body_battery_high", "Body Battery high", "score", "/ 100", 0,
               column="body_battery_high", direction="higher_better", intraday=True),
    MetricSpec("body_battery_low", "Body Battery low", "score", "/ 100", 0,
               column="body_battery_low", direction="higher_better", intraday=True),
    MetricSpec("stress_avg", "Stress avg", "score", "/ 100", 0,
               column="stress_avg", direction="lower_better", intraday=True),
    MetricSpec("stress_max", "Stress max", "score", "/ 100", 0,
               column="stress_max", direction="lower_better", intraday=True),
    MetricSpec("training_readiness", "Training readiness", "score", "/ 100", 0,
               column="training_readiness", direction="higher_better"),
    MetricSpec("acute_load", "Acute load", "load", "load", 0, column="acute_load"),
    MetricSpec("chronic_load", "Chronic load", "load", "load", 0, column="chronic_load"),
    MetricSpec("acwr_percent", "ACWR", "percent", "%", 0, column="acwr_percent"),
    # Sleep
    MetricSpec("sleep_score", "Sleep score", "score", "/ 100", 0,
               column="sleep_score", direction="higher_better"),
    MetricSpec("sleep_duration_sec", "Sleep duration", "duration", "sec", 0,
               column="sleep_duration_sec", direction="higher_better"),
    MetricSpec("sleep_deep_sec", "Deep sleep", "duration", "sec", 0, column="sleep_deep_sec"),
    MetricSpec("sleep_light_sec", "Light sleep", "duration", "sec", 0, column="sleep_light_sec"),
    MetricSpec("sleep_rem_sec", "REM sleep", "duration", "sec", 0, column="sleep_rem_sec"),
    MetricSpec("sleep_awake_sec", "Awake time", "duration", "sec", 0,
               column="sleep_awake_sec", direction="lower_better"),
    MetricSpec("sleep_avg_hr", "Average overnight HR", "bpm", "bpm", 1,
               column="sleep_avg_hr", direction="lower_better"),
    MetricSpec("sleep_avg_hrv", "Average overnight HRV", "ms", "ms", 1,
               column="sleep_avg_hrv", direction="higher_better"),
    MetricSpec("sleep_avg_respiration", "Sleep respiration", "br_min", "br/min", 1,
               column="sleep_avg_respiration"),
    MetricSpec("sleep_spo2", "Overnight SpO₂", "percent", "%", 1,
               column="sleep_spo2", direction="higher_better"),
    # Activity & energy
    MetricSpec("steps", "Steps", "steps", "steps", 0, column="steps", intraday=True),
    MetricSpec("distance_m", "Distance", "km", "km", 2, column="distance_m", intraday=True),
    MetricSpec("intensity_minutes", "Intensity minutes", "minutes", "min", 0,
               derive=_intensity_minutes, intraday=True),
    MetricSpec("calories_active", "Calories active", "kcal", "kcal", 0,
               column="calories_active", intraday=True),
    MetricSpec("calories_total", "Calories total", "kcal", "kcal", 0,
               column="calories_total", intraday=True),
    MetricSpec("hydration_ml", "Hydration", "ml", "mL", 0,
               column="hydration_ml", intraday=True),
    MetricSpec("floors_up", "Floors up", "floors", "floors", 0,
               column="floors_up", intraday=True),
    MetricSpec("floors_down", "Floors down", "floors", "floors", 0,
               column="floors_down", intraday=True),
    # Cardio, oxygen & respiration
    MetricSpec("vo2_max", "VO₂ max", "vo2", "mL/kg/min", 1,
               column="vo2_max", direction="higher_better"),
    MetricSpec("spo2_avg", "SpO₂ avg", "percent", "%", 1, column="spo2_avg", intraday=True),
    MetricSpec("respiration_avg", "Respiration avg", "br_min", "br/min", 1,
               column="respiration_avg", intraday=True),
)

SPECS_BY_KEY: dict[str, MetricSpec] = {spec.key: spec for spec in METRIC_SPECS}


def _percentile(sorted_values: list[float], q: float) -> float:
    """Linear-interpolated percentile (same convention as NumPy's default)."""
    n = len(sorted_values)
    if n == 0:
        raise ValueError("percentile of empty list")
    if n == 1:
        return sorted_values[0]
    position = (n - 1) * (q / 100.0)
    low = math.floor(position)
    high = math.ceil(position)
    if low == high:
        return sorted_values[low]
    fraction = position - low
    return sorted_values[low] + (sorted_values[high] - sorted_values[low]) * fraction


def _robust_sigma(values: list[float], median: float) -> float:
    """Robust spread: 1.4826 * MAD, falling back to IQR then population SD."""
    mad = statistics.median(abs(value - median) for value in values)
    sigma = _MAD_SCALE * mad
    if sigma > 0:
        return sigma
    ordered = sorted(values)
    iqr = _percentile(ordered, 75) - _percentile(ordered, 25)
    if iqr > 0:
        return iqr / 1.349
    return statistics.pstdev(values)


def _round(value: float | None, digits: int = 4) -> float | None:
    if value is None or not math.isfinite(value):
        return None
    return round(value, digits)


def _series_for(spec: MetricSpec, rows: list[dict[str, Any]]) -> list[tuple[str, float]]:
    series: list[tuple[str, float]] = []
    for row in rows:
        day = row.get("date")
        if not isinstance(day, str) or not day:
            continue
        value = spec.extract(row)
        if value is not None:
            series.append((day, value))
    series.sort(key=lambda item: item[0])
    return series


def _evaluate_series(
    spec: MetricSpec,
    series: list[tuple[str, float]],
    *,
    today_iso: str,
) -> dict[str, Any] | None:
    """Evaluate the latest entry in ``series`` against its prior 90-day baseline."""
    if not series:
        return None
    reading_date, value = series[-1]
    entry: dict[str, Any] = {
        "value": value,
        "date": reading_date,
        "label": spec.label,
        "unit": spec.unit,
        "kind": spec.kind,
        "digits": spec.digits,
        "direction": spec.direction,
        "status": "normal",
        "is_outlier": False,
        "side": None,
        "median": None,
        "usual_low": None,
        "usual_high": None,
        "percentile": None,
        "robust_z": None,
        "sample_count": 0,
        "window_start": None,
        "window_end": None,
    }

    # Today's intraday values are partial days, not comparable with completed ones.
    if spec.intraday and reading_date >= today_iso:
        entry["status"] = "in_progress"
        return entry

    try:
        reading_day = date.fromisoformat(reading_date)
    except ValueError:
        entry["status"] = "insufficient"
        return entry

    window_start = (reading_day - timedelta(days=BASELINE_WINDOW_DAYS)).isoformat()
    baseline = [
        (day, val)
        for day, val in series[:-1]
        if window_start <= day < reading_date
    ]
    entry["sample_count"] = len(baseline)
    if baseline:
        entry["window_start"] = baseline[0][0]
        entry["window_end"] = baseline[-1][0]

    if len(baseline) < MIN_BASELINE_SAMPLES:
        entry["status"] = "insufficient"
        return entry

    values = [val for _, val in baseline]
    ordered = sorted(values)
    median = statistics.median(ordered)
    sigma = _robust_sigma(values, median)
    usual_low = _percentile(ordered, LOWER_PERCENTILE)
    usual_high = _percentile(ordered, UPPER_PERCENTILE)
    percentile_below = 100.0 * bisect.bisect_left(ordered, value) / len(ordered)
    robust_z = abs(value - median) / sigma if sigma > 0 else 0.0

    is_outlier = (
        sigma > 0
        and robust_z >= OUTLIER_Z_THRESHOLD
        and (value < usual_low or value > usual_high)
    )
    side = "high" if value > median else "low"

    entry.update(
        {
            "status": "outlier" if is_outlier else "normal",
            "is_outlier": is_outlier,
            "side": side if is_outlier else None,
            "median": _round(median),
            "usual_low": _round(usual_low),
            "usual_high": _round(usual_high),
            "percentile": _round(percentile_below, 2),
            "robust_z": _round(robust_z, 2),
        }
    )
    return entry


def compute_baselines(as_of: str | None = None) -> dict[str, Any]:
    """Compute personal baselines and outlier flags for the latest readings.

    ``as_of`` optionally limits the data to ``YYYY-MM-DD`` (inclusive), which
    lets callers evaluate a historical day later. Raises ``ValueError`` for a
    malformed date.
    """
    anchor: str | None = None
    if as_of is not None and as_of.strip():
        anchor = as_of.strip()
        try:
            date.fromisoformat(anchor)
        except ValueError as exc:
            raise ValueError("date must be YYYY-MM-DD") from exc

    rows = db.get_daily_vitals(0)
    if anchor is not None:
        rows = [row for row in rows if str(row.get("date") or "") <= anchor]

    today_iso = date.today().isoformat()
    metrics: dict[str, Any] = {}
    for spec in METRIC_SPECS:
        series = _series_for(spec, rows)
        entry = _evaluate_series(spec, series, today_iso=today_iso)
        if entry is not None:
            metrics[spec.key] = entry

    return {
        "as_of": anchor or today_iso,
        "window_days": BASELINE_WINDOW_DAYS,
        "min_samples": MIN_BASELINE_SAMPLES,
        "z_threshold": OUTLIER_Z_THRESHOLD,
        "percentile_low": LOWER_PERCENTILE,
        "percentile_high": UPPER_PERCENTILE,
        "metrics": metrics,
    }
