"""Offline K-line sample audit. No SDK, network, credentials or cache writes.

Each input is a previously captured JSON object with explicit symbol, period,
and bars. Caller must independently establish provenance and capture times.
"""
import argparse
import json
import math
import sys
from pathlib import Path

FIELDS = ("open", "high", "low", "close", "volume")
OPTIONAL = ("openInterest", "closeInterest")


def finite(value):
    return type(value) in (int, float) and math.isfinite(value)


def count(value):
    return finite(value) and value >= 0 and int(value) == value


def index_sample(payload, symbol, period):
    if not isinstance(payload, dict):
        raise ValueError("sample_not_object")
    if payload.get("symbol") != symbol or type(payload.get("period")) is not int or payload["period"] != period:
        raise ValueError("sample_identity_missing_or_mismatch")
    rows = payload.get("bars")
    if not isinstance(rows, list):
        raise ValueError("bars_not_array")
    indexed = {}
    previous = None
    for bar in rows:
        if not isinstance(bar, dict):
            raise ValueError("bar_not_object")
        t = bar.get("time")
        if type(t) is not int or t <= 0:
            raise ValueError("invalid_timestamp")
        if t in indexed:
            raise ValueError("duplicate_timestamp")
        if previous is not None and t < previous:
            raise ValueError("unordered_timestamps")
        if not all(finite(bar.get(field)) for field in FIELDS) or not count(bar["volume"]):
            raise ValueError("invalid_ohlcv")
        if bar["high"] < max(bar["open"], bar["close"], bar["low"]) or bar["low"] > min(bar["open"], bar["close"]):
            raise ValueError("invalid_ohlc_bounds")
        if any(bar.get(f) is not None and not count(bar[f]) for f in OPTIONAL):
            raise ValueError("invalid_open_interest")
        indexed[t] = bar
        previous = t
    return indexed


def compare(reference, candidate, symbol, period, min_overlap=20):
    """Compare completed overlap only, not inferred continuous wall-clock bars.

    The last candle of each capture may still be forming. Exclude both tails
    conservatively using the earlier last timestamp. Outside overlap is coverage,
    not evidence of a hole. Reference is a caller-supplied sample, not authenticated.
    """
    if type(min_overlap) is not int or min_overlap < 1:
        raise ValueError("invalid_min_overlap")
    left = index_sample(reference, symbol, period)
    right = index_sample(candidate, symbol, period)
    result = {
        "symbol": symbol, "period": period, "min_overlap": min_overlap,
        "reference_count": len(left), "candidate_count": len(right),
        "reference_range": [min(left), max(left)] if left else None,
        "candidate_range": [min(right), max(right)] if right else None,
        "completed_overlap": 0, "reference_only": [], "candidate_only": [],
        "mismatches": [], "optional_compared": {f: 0 for f in OPTIONAL},
        "optional_missing": {f: 0 for f in OPTIONAL},
        "status": "insufficient_overlap",
        "scope": "completed_overlap_only; provenance_not_verified",
    }
    if not left or not right:
        return result
    start, stop = max(min(left), min(right)), min(max(left), max(right))
    ltimes = {t for t in left if start <= t < stop}
    rtimes = {t for t in right if start <= t < stop}
    common = sorted(ltimes & rtimes)
    result["completed_overlap"] = len(common)
    result["reference_only"] = sorted(ltimes - rtimes)
    result["candidate_only"] = sorted(rtimes - ltimes)
    for t in common:
        a, b = left[t], right[t]
        diff = [f for f in FIELDS if a[f] != b[f]]
        for f in OPTIONAL:
            if a.get(f) is None or b.get(f) is None:
                result["optional_missing"][f] += 1
                continue
            result["optional_compared"][f] += 1
            if a[f] != b[f]:
                diff.append(f)
        if diff:
            result["mismatches"].append({"time": t, "fields": diff})
    if result["mismatches"] or result["reference_only"] or result["candidate_only"]:
        result["status"] = "mismatch"
    elif len(common) >= min_overlap:
        result["status"] = "matched_completed_overlap"
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--symbol", required=True)
    parser.add_argument("--period", type=int, required=True)
    parser.add_argument("--min-overlap", type=int, default=20)
    args = parser.parse_args()
    try:
        if args.period <= 0:
            raise ValueError("invalid_period")
        samples = [json.loads(p.read_text(encoding="utf-8")) for p in (args.reference, args.candidate)]
        result = compare(*samples, args.symbol, args.period, args.min_overlap)
    except (OSError, ValueError, TypeError, OverflowError) as exc:
        # No raw file contents or arbitrary exception text in the report.
        print(json.dumps({"status": "invalid_input", "error_type": type(exc).__name__}))
        return 2
    print(json.dumps(result, ensure_ascii=False, indent=2, allow_nan=False))
    return 0 if result["status"] == "matched_completed_overlap" else 1


if __name__ == "__main__":
    sys.exit(main())
