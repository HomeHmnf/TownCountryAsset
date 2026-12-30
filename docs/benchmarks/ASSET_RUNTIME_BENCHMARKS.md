# TownCountryAsset runtime benchmark protocol

## Purpose

This suite establishes a repeatable baseline before further optimization. It is diagnostic: it does not change production code, generated assets, schemas, or runtime API behavior, and it does not enforce machine-dependent timing thresholds.

Run it on an idle machine and retain the JSON reports with the exact commit, Godot/Python versions, OS, CPU, memory, and asset snapshot identity. Compare runs only when those conditions are materially equivalent.

## Test dimensions

### Godot runtime

`tests/godot/benchmark_country_assets.gd` measures:

- Country lookup hit, miss, and normalized alias/key lookup.
- Defensive-copy cost for source attributes.
- Region lookup plus defensive copies.
- First geometry access for each low/medium/high profile using a fresh runtime instance (file read, JSON parse, cache initialization and first lookup).
- Warm geometry access (cached lookup plus public deep copy).
- Warm SVG generation (bounds traversal, coordinate conversion, path construction and final string assembly).

Each warm operation has a warm-up and 21 measured samples. The report includes per-operation microseconds, min, median, mean, p95, maximum, and operations per second. Cold profile first access is timed exactly once on a fresh instance, without warm-up.

The process memory fields are Godot-wide static-memory counters. They are useful context but do not attribute allocation to a particular operation. Use an OS process monitor for RSS/peak-RSS observations during cold profile runs; record the tool and sampling interval.

The report also includes a region diagnostic (the number of countries returned by the benchmark's Asia query) and, per geometry profile, input bytes, geometry count, aggregate and per-country position/ring/polygon counts, and the UTF-8 byte total of SVG strings generated for all countries. These diagnostics run after timed operations and do not contribute to warm-operation timings. Godot static-memory counters are captured before this additional diagnostic pass.

### Python offline SVG pipeline

`tools/benchmark_country_assets.py` measures:

- JSON parse time for each geometry profile, excluding disk I/O.
- Full-country SVG rendering throughput for each profile.
- Input file sizes, geometry counts, generated SVG bytes and Python-tracked peak allocations.
- Per-country position, ring and polygon complexity distributions (min/median/p95/max).
- A separate instrumented all-country pass that accumulates bounds/coordinate collection, path construction, and XML serialization time. These stage timings are diagnostic and are not included in the uninstrumented throughput measurement.

It does not include filesystem output/write latency. `tracemalloc` does not capture all native allocations or total process RSS.

## Commands (Fish)

From the repository root:

```fish
uv sync --extra dev
uv run pytest -q tests/test_asset_benchmark.py tests/test_svg_generator.py
```

Godot runtime benchmark:

```fish
$GODOT --headless --path . --script tests/godot/benchmark_country_assets.gd -- --data res://generated/town_country_asset --iterations 1000 --output user://country-assets-runtime-benchmark.json
```

The output path is inside Godot's user data directory. Resolve it from the Godot output or use an absolute writable path if preferred.

Python benchmark:

```fish
uv run python tools/benchmark_country_assets.py --data generated/town_country_asset --iterations 7 --output reports/benchmarks/offline-svg.json
```

The report directory is local output; do not commit raw machine-specific measurements unless explicitly intended.

## Controlled experiment protocol

1. Use the same checkout, asset directory, Godot executable, Python environment and power/performance profile.
2. Close other CPU- or disk-intensive work. Do not run both benchmarks simultaneously.
3. Run the Godot benchmark three times in separate processes. Keep all three JSON outputs; report median-of-run medians for each warm operation and retain the spread. Cold profile values are single observations per process.
4. Run the Python benchmark three times with seven samples per operation. Preserve all reports.
5. Record cold profile first-access timings separately from warm cached timings.
6. Repeat on the target Android device only after desktop/headless baseline is understood. Headless timings are not a substitute for mobile runtime measurements.
7. Do not compare results from different asset snapshots or profile files without noting their hashes and sizes.

## Interpretation

- High cold-load time with low warm-access time points toward file I/O, JSON parsing or cache construction; this benchmark groups those cold stages. A follow-up instrumented build would be needed to split them safely.
- High warm geometry time points toward public deep-copy cost or dictionary traversal.
- High SVG time points toward bounds traversal, coordinate conversion, numeric formatting or string construction.
- Large high-profile parse time and peak memory relative to low/medium suggest profile complexity is a major cost.
- A low lookup time does not imply low allocation: public APIs intentionally return deep copies.
- Do not infer memory safety from `tracemalloc` or Godot static-memory counters alone. Capture process RSS/peak RSS independently.

## Required detailed result review

For every run, inspect:

- Environment and exact commit.
- Asset file byte sizes and country/geometry counts.
- Cold profile load per detail tier.
- Warm geometry lookup/copy per tier.
- Lookup hit/miss/normalized-key distributions.
- Attribute and region-copy costs.
- SVG generation per tier and output byte volume.
- Per-country geometry complexity distributions and the separate SVG stage diagnostics; do not add these instrumented stage times to the uninstrumented throughput time.
- Sample spread, outliers and run-to-run variance.
- Memory counters plus externally measured RSS/peak RSS.
- Whether the slowest stage is CPU-bound, I/O-bound, allocation/copy-bound or geometry-complexity-bound.
- Limitations and confidence: no conclusions from a single run.

No optimization should be selected from one metric in isolation. Preserve public copy semantics and output compatibility unless a separately reviewed change explicitly revises those contracts.
