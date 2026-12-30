extends SceneTree
## Diagnostic runtime benchmark; see docs/benchmarks/ASSET_RUNTIME_BENCHMARKS.md.

const CountryAssetsScript = preload("res://addons/town_country_asset/runtime/country_assets.gd")
const DEFAULT_DATA := "res://generated/town_country_asset"
const DEFAULT_ITERATIONS := 1000
const WARMUP := 100
const SAMPLE_COUNT := 21

var _data_root := DEFAULT_DATA
var _iterations := DEFAULT_ITERATIONS
var _output_path := "user://country-assets-runtime-benchmark.json"


func _initialize() -> void:
    call_deferred("_run")


func _run() -> void:
    _parse_args()
    var metadata = JSON.parse_string(FileAccess.get_file_as_string(_data_root.path_join("countries.json")))
    assert(metadata is Dictionary, "Could not parse benchmark metadata")
    var countries: Array = metadata.get("countries", [])
    assert(not countries.is_empty(), "No countries found in benchmark data")
    var ids: Array[String] = []
    for country in countries:
        ids.append(str(country.get("id", "")))

    var assets = CountryAssetsScript.new(_data_root)
    var results := {}
    results["country_lookup_hit"] = _measure(func(): assets.get_country(ids[0]), _iterations)
    results["country_lookup_miss"] = _measure(func(): assets.get_country("__MISSING__"), _iterations)
    results["country_lookup_normalized"] = _measure(func(): assets.get_country(" " + ids[0].to_lower() + " "), _iterations)
    results["attributes_copy"] = _measure(func(): assets.get_all_attributes(ids[0]), _iterations)
    results["region_lookup_copy"] = _measure(func(): assets.get_countries_by_region("Asia"), maxi(1, int(_iterations / 10)))

    var cold_profile := {}
    for profile in ["low", "medium", "high"]:
        var cold_started := Time.get_ticks_usec()
        var cold_assets = CountryAssetsScript.new(_data_root)
        var cold_value: Dictionary = cold_assets.get_geometry(ids[0], profile)
        var cold_elapsed := float(Time.get_ticks_usec() - cold_started)
        cold_profile[profile] = {"first_access_us": cold_elapsed, "geometry_found": not cold_value.is_empty()}
        results["geometry_warm_copy_" + profile] = _measure(func(): assets.get_geometry(ids[0], profile), _iterations)
        results["svg_warm_" + profile] = _measure(func(): assets.get_country_svg(ids[0], profile), maxi(1, int(_iterations / 10)))

    var report := {
        "schema_version": 1,
        "benchmark": "town_country_asset_godot_runtime",
        "godot_version": Engine.get_version_info(),
        "data_root": _data_root,
        "country_count": ids.size(),
        "iterations": _iterations,
        "memory_after_benchmarks_bytes": OS.get_static_memory_usage(),
        "memory_peak_bytes": OS.get_static_memory_peak_usage(),
        "cold_profile_first_access": cold_profile,
        "results": results,
        "notes": [
            "Cold first-access timing uses a fresh CountryAssets instance and includes file read, JSON parse, cache initialization and lookup.",
            "Warm geometry timing includes the public defensive deep copy.",
            "SVG timing includes bounds traversal, coordinate conversion, path construction and final string assembly.",
            "Memory counters are process-wide Godot static-memory counters, not per-operation allocation attribution.",
            "Run three separate process invocations; do not infer stable performance from one run."
        ]
    }
    var file := FileAccess.open(_output_path, FileAccess.WRITE)
    assert(file != null, "Could not open benchmark output: " + _output_path)
    file.store_string(JSON.stringify(report, "\t"))
    file.close()
    print("CountryAssets runtime benchmark written: " + _output_path)
    print(JSON.stringify(results, "\t"))
    quit(0)


func _measure(operation: Callable, count: int) -> Dictionary:
    for _index in range(WARMUP):
        operation.call()
    var samples: Array[float] = []
    for _sample in range(SAMPLE_COUNT):
        var started := Time.get_ticks_usec()
        for _iteration in range(count):
            operation.call()
        samples.append(float(Time.get_ticks_usec() - started) / float(count))
    samples.sort()
    var total := 0.0
    for sample in samples:
        total += sample
    var p95_index := int(ceil(float(SAMPLE_COUNT - 1) * 0.95))
    var median := samples[int(SAMPLE_COUNT / 2)]
    return {
        "iterations_per_sample": count,
        "sample_count": SAMPLE_COUNT,
        "samples_us_per_operation": samples,
        "min_us": samples[0],
        "median_us": median,
        "mean_us": total / samples.size(),
        "p95_us": samples[p95_index],
        "max_us": samples[-1],
        "operations_per_second_at_median": 1000000.0 / maxf(median, 0.000001)
    }


func _parse_args() -> void:
    var args := OS.get_cmdline_user_args()
    var index := 0
    while index < args.size():
        match args[index]:
            "--data":
                index += 1
                if index < args.size():
                    _data_root = args[index]
            "--iterations":
                index += 1
                if index < args.size():
                    _iterations = maxi(1, int(args[index]))
            "--output":
                index += 1
                if index < args.size():
                    _output_path = args[index]
        index += 1
