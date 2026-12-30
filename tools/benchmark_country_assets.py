#!/usr/bin/env python3
"""Measure offline JSON parsing and SVG rendering against a compiled asset snapshot.

This is diagnostic tooling, not a pass/fail performance gate. It writes a JSON
report and never modifies the input asset directory.
"""
from __future__ import annotations

import argparse
import json
import statistics
import time
import tracemalloc
from pathlib import Path
from typing import Callable

try:
    from .generate_country_svgs import geometry_to_svg, PROFILES
except ImportError:  # Direct execution: python tools/benchmark_country_assets.py
    from generate_country_svgs import geometry_to_svg, PROFILES


def percentile(values: list[float], fraction: float) -> float:
    ordered = sorted(values)
    if not ordered:
        return 0.0
    index = min(len(ordered) - 1, max(0, round((len(ordered) - 1) * fraction)))
    return ordered[index]


def measure(operation: Callable[[], object], iterations: int) -> dict[str, float]:
    operation()  # warm-up, excluded from samples
    samples: list[float] = []
    for _ in range(iterations):
        start = time.perf_counter_ns()
        operation()
        samples.append((time.perf_counter_ns() - start) / 1_000_000)
    return {
        "iterations": float(iterations),
        "min_ms": min(samples),
        "median_ms": statistics.median(samples),
        "mean_ms": statistics.fmean(samples),
        "p95_ms": percentile(samples, 0.95),
        "max_ms": max(samples),
    }


def run_benchmark(data_dir: Path, iterations: int) -> dict:
    metadata_path = data_dir / "countries.json"
    metadata_bytes = metadata_path.stat().st_size
    metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
    countries = metadata["countries"]
    country_ids = [country["id"] for country in countries]
    profile_results = {}
    total_svg_bytes = 0
    total_rings = 0
    total_positions = 0

    for profile in PROFILES:
        path = data_dir / f"geometry_{profile}.json"
        raw = path.read_text(encoding="utf-8")
        payload = json.loads(raw)
        geometries = payload["geometries"]
        if set(country_ids) - set(geometries):
            raise ValueError(f"{profile}: geometry is missing country IDs")
        parse_result = measure(lambda raw=raw: json.loads(raw), iterations)
        tracemalloc.start()
        render_samples: list[float] = []
        rendered_bytes = 0
        for _ in range(iterations):
            start = time.perf_counter_ns()
            batch = [geometry_to_svg(geometries[country_id]) for country_id in country_ids]
            render_samples.append((time.perf_counter_ns() - start) / 1_000_000)
            rendered_bytes = sum(len(svg.encode("utf-8")) for svg in batch)
        _, peak_bytes = tracemalloc.get_traced_memory()
        tracemalloc.stop()
        render_result = {
            "iterations": iterations,
            "min_ms": min(render_samples),
            "median_ms": statistics.median(render_samples),
            "mean_ms": statistics.fmean(render_samples),
            "p95_ms": percentile(render_samples, 0.95),
            "max_ms": max(render_samples),
            "countries_per_second_at_median": (
                len(country_ids) / (statistics.median(render_samples) / 1000)
                if statistics.median(render_samples) else 0.0
            ),
        }
        profile_results[profile] = {
            "input_file_bytes": path.stat().st_size,
            "geometry_count": len(geometries),
            "json_parse": parse_result,
            "render_all_country_svgs": render_result,
            "tracemalloc_peak_bytes": peak_bytes,
            "svg_bytes_last_iteration": rendered_bytes,
        }
        total_svg_bytes += rendered_bytes

    return {
        "schema_version": 1,
        "benchmark": "town_country_asset_offline_svg",
        "data_dir": str(data_dir),
        "country_count": len(countries),
        "metadata_file_bytes": metadata_bytes,
        "profiles": profile_results,
        "notes": [
            "Times are wall-clock measurements on this machine; compare only under controlled conditions.",
            "tracemalloc measures Python-tracked allocations, not total process RSS or native-library memory.",
            "JSON parse measurements exclude disk I/O; file sizes are reported separately.",
            "SVG batch measurements render every country once per sample and retain only the final batch.",
        ],
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, default=Path("generated/town_country_asset"))
    parser.add_argument("--iterations", type=int, default=7)
    parser.add_argument("--output", type=Path, default=Path("reports/benchmarks/offline-svg.json"))
    args = parser.parse_args()
    if args.iterations < 3:
        parser.error("--iterations must be at least 3")
    report = run_benchmark(args.data, args.iterations)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(f"Benchmark report: {args.output}")
    print(f"Countries: {report['country_count']}")
    for profile, result in report["profiles"].items():
        render = result["render_all_country_svgs"]
        print(f"{profile}: parse median {result['json_parse']['median_ms']:.3f} ms; "
              f"all-country SVG median {render['median_ms']:.3f} ms; "
              f"peak traced memory {result['tracemalloc_peak_bytes'] / 1024 / 1024:.2f} MiB")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
