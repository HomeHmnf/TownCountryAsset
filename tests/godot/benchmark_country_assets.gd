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

    var asia_countries: Array = assets.get_countries_by_region("Asia")
    var region_diagnostics := {
        "region": "Asia",
        "returned_country_count": asia_countries.size(),
    }

    var cold_profile := {}
    for profile in ["low", "medium", "high"]:
        var cold_started := Time.get_ticks_usec()
        var cold_assets = CountryAssetsScript.new(_data_root)
        var cold_value: Dictionary = cold_assets.get_geometry(ids[0], profile)
        var cold_elapsed := float(Time.get_ticks_usec() - cold_started)
        cold_profile[profile] = {"first_access_us": cold_elapsed, "geometry_found": not cold_value.is_empty()}
        results["geometry_warm_copy_" + profile] = _measure(func(): assets.get_geometry(ids[0], profile), _iterations)
        results["svg_warm_" + profile] = _measure(func(): assets.get_country_svg(ids[0], profile), maxi(1, int(_iterations / 10)))

    var memory_after_timed_operations := OS.get_static_memory_usage()
    var memory_peak_after_timed_operations := OS.get_static_memory_peak_usage()

    # Diagnostics deliberately run outside the timed operations above. They
    # inspect the profile payload and render one SVG per country to establish
    # complexity and output-volume context without contaminating warm timings.
    var geometry_diagnostics := {}
    for profile in ["low", "medium", "high"]:
        geometry_diagnostics[profile] = _profile_diagnostics(profile, ids, assets)

    var report := {
        "schema_version": 2,
        "benchmark": "town_country_asset_godot_runtime",
        "godot_version": Engine.get_version_info(),
        "data_root": _data_root,
        "country_count": ids.size(),
        "iterations": _iterations,
        "memory_after_timed_operations_bytes": memory_after_timed_operations,
        "memory_peak_after_timed_operations_bytes": memory_peak_after_timed_operations,
        "cold_profile_first_access": cold_profile,
        "region_diagnostics": region_diagnostics,
        "geometry_diagnostics": geometry_diagnostics,
        "results": results,
        "notes": [
            "Cold first-access timing uses a fresh CountryAssets instance and includes file read, JSON parse, cache initialization and lookup.",
            "Warm geometry timing includes the public defensive deep copy.",
            "Warm SVG timing includes bounds traversal, coordinate conversion, path construction and final string assembly.",
            "Geometry complexity and all-country SVG byte diagnostics run separately after timed operations.",
            "Memory counters are process-wide Godot static-memory counters captured before the additional all-country diagnostics; they are not per-operation allocation attribution.",
            "Run three separate process invocations; do not infer stable performance from one run."
        ]
    }
    var file := FileAccess.open(_output_path, FileAccess.WRITE)
    assert(file != null, "Could not open benchmark output: " + _output_path)
    file.store_string(JSON.stringify(report, "\t"))
    file.close()
    print("CountryAssets runtime benchmark written: " + _output_path)
    print(JSON.stringify(report, "\t"))
    quit(0)


func _profile_diagnostics(profile: String, ids: Array[String], assets: Variant) -> Dictionary:
    var path := _data_root.path_join("geometry_%s.json" % profile)
    var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
    assert(parsed is Dictionary, "Could not parse geometry profile: " + path)
    var geometries = parsed.get("geometries", {})
    assert(geometries is Dictionary, "Invalid geometries object: " + path)

    var position_counts: Array[int] = []
    var ring_counts: Array[int] = []
    var polygon_counts: Array[int] = []
    var totals := {"positions": 0, "rings": 0, "polygons": 0}
    for country_id in ids:
        var geometry = geometries.get(country_id, {})
        assert(geometry is Dictionary, "Missing geometry for " + country_id + " in " + profile)
        var complexity := {"positions": 0, "rings": 0, "polygons": 0}
        _collect_geometry_complexity(geometry.get("coordinates", []), complexity)
        var geometry_type := str(geometry.get("type", ""))
        if geometry_type == "Polygon":
            complexity["polygons"] = 1
        elif geometry_type == "MultiPolygon":
            var coordinates = geometry.get("coordinates", [])
            complexity["polygons"] = coordinates.size() if coordinates is Array else 0
        position_counts.append(complexity["positions"])
        ring_counts.append(complexity["rings"])
        polygon_counts.append(complexity["polygons"])
        totals["positions"] += complexity["positions"]
        totals["rings"] += complexity["rings"]
        totals["polygons"] += complexity["polygons"]

    var svg_output_bytes := 0
    var svg_country_count := 0
    for country_id in ids:
        var svg: String = assets.get_country_svg(country_id, profile)
        if not svg.is_empty():
            svg_output_bytes += svg.to_utf8_buffer().size()
            svg_country_count += 1

    return {
        "input_file_bytes": FileAccess.get_file_as_bytes(path).size(),
        "geometry_count": geometries.size(),
        "geometry_complexity_totals": totals,
        "geometry_complexity_per_country": {
            "positions": _summarize_counts(position_counts),
            "rings": _summarize_counts(ring_counts),
            "polygons": _summarize_counts(polygon_counts),
        },
        "svg_output_bytes_all_countries": svg_output_bytes,
        "svg_country_count": svg_country_count,
    }


func _collect_geometry_complexity(value: Variant, metrics: Dictionary) -> void:
    if _is_position(value):
        metrics["positions"] += 1
        return
    if not value is Array or value.is_empty():
        return
    if _is_position(value[0]):
        metrics["rings"] += 1
        for point in value:
            if _is_position(point):
                metrics["positions"] += 1
        return
    for child in value:
        _collect_geometry_complexity(child, metrics)


func _is_position(value: Variant) -> bool:
    if not value is Array or value.size() < 2:
        return false
    var x_type := typeof(value[0])
    var y_type := typeof(value[1])
    return (x_type == TYPE_FLOAT or x_type == TYPE_INT) and (y_type == TYPE_FLOAT or y_type == TYPE_INT)


func _summarize_counts(values: Array[int]) -> Dictionary:
    if values.is_empty():
        return {"min": 0, "median": 0.0, "p95": 0, "max": 0}
    var ordered := values.duplicate()
    ordered.sort()
    var middle := int(ordered.size() / 2)
    var median := float(ordered[middle])
    if ordered.size() % 2 == 0:
        median = (float(ordered[middle - 1]) + float(ordered[middle])) * 0.5
    var p95_index := int(ceil(float(ordered.size() - 1) * 0.95))
    return {
        "min": ordered[0],
        "median": median,
        "p95": ordered[p95_index],
        "max": ordered[-1],
    }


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
