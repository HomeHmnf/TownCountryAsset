class_name CountryAssets
extends RefCounted
## Reader and lightweight SVG renderer for JSON emitted by the country compiler.

const DATA_ROOT := "res://generated/town_country_asset"
const SVG_SIZE := 512.0
const SVG_PADDING := 8.0

var _data_root: String
var _metadata: Dictionary = {}
var _country_index: Dictionary = {}
var _countries_by_region: Dictionary = {}
var _geometry_cache: Dictionary = {}


func _init(data_root: String = DATA_ROOT) -> void:
    _data_root = data_root
    var path := _data_root.path_join("countries.json")
    if not FileAccess.file_exists(path):
        push_warning("TownCountryAsset metadata not found: %s" % path)
        return
    var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
    if parsed is Dictionary:
        _metadata = parsed
        _build_metadata_indexes()
    else:
        push_error("Invalid TownCountryAsset metadata JSON: %s" % path)


func _build_metadata_indexes() -> void:
    _country_index.clear()
    _countries_by_region.clear()
    for country_value in _metadata.get("countries", []):
        if not country_value is Dictionary:
            continue
        var country: Dictionary = country_value
        _index_country_key(country.get("iso3", ""), country)
        _index_country_key(country.get("id", ""), country)
        _index_country_key(country.get("name", ""), country)
        for alias in country.get("aliases", []):
            _index_country_key(alias, country)
        for region in country.get("regions", []):
            var region_key := str(region)
            if not _countries_by_region.has(region_key):
                _countries_by_region[region_key] = []
            _countries_by_region[region_key].append(country)


func _index_country_key(value: Variant, country: Dictionary) -> void:
    var key := str(value).strip_edges().to_lower()
    if not key.is_empty() and not _country_index.has(key):
        # Preserve the original linear scan's first-country-wins behavior
        # when identifiers, names, or aliases collide.
        _country_index[key] = country


func _find_country(code_or_id: String) -> Dictionary:
    var query := code_or_id.strip_edges().to_lower()
    var country = _country_index.get(query, {})
    return country if country is Dictionary else {}


func get_country(code_or_id: String) -> Dictionary:
    return _find_country(code_or_id).duplicate(true)


func get_all_attributes(code_or_id: String) -> Dictionary:
    var country := _find_country(code_or_id)
    var attributes = country.get("source_attributes", {})
    return attributes.duplicate(true) if attributes is Dictionary else {}


func get_countries_by_region(region: String) -> Array:
    var countries: Array = _countries_by_region.get(region, [])
    var result: Array = []
    for country in countries:
        result.append(country.duplicate(true))
    return result


func _find_geometry(code_or_id: String, profile: String) -> Dictionary:
    if not ["low", "medium", "high"].has(profile):
        push_warning("Unknown geometry profile: %s" % profile)
        return {}
    if not _geometry_cache.has(profile):
        var path := _data_root.path_join("geometry_%s.json" % profile)
        if not FileAccess.file_exists(path):
            push_warning("TownCountryAsset geometry not found: %s" % path)
            return {}
        var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
        if not parsed is Dictionary:
            push_error("Invalid geometry JSON: %s" % path)
            return {}
        var geometries = parsed.get("geometries", {})
        if not geometries is Dictionary:
            push_error("Invalid geometry collection in: %s" % path)
            return {}
        _geometry_cache[profile] = geometries
    var country := _find_country(code_or_id)
    var internal_id: String = str(country.get("id", ""))
    var geometries: Dictionary = _geometry_cache[profile]
    var geometry = geometries.get(internal_id, {})
    return geometry if geometry is Dictionary else {}


func get_geometry(code_or_id: String, profile: String = "medium") -> Dictionary:
    return _find_geometry(code_or_id, profile).duplicate(true)


func get_country_svg(code_or_id: String, profile: String = "medium") -> String:
    var geometry := _find_geometry(code_or_id, profile)
    if geometry.is_empty():
        return ""
    var geometry_type: String = str(geometry.get("type", ""))
    if not ["Polygon", "MultiPolygon"].has(geometry_type):
        push_warning("SVG renderer supports Polygon and MultiPolygon, got: %s" % geometry_type)
        return ""

    var bounds := [INF, -INF, INF, -INF]
    _collect_bounds(geometry.get("coordinates", []), bounds)
    if bounds[0] == INF:
        return ""

    var span_x := maxf(bounds[1] - bounds[0], 0.000001)
    var span_y := maxf(bounds[3] - bounds[2], 0.000001)
    var usable := SVG_SIZE - SVG_PADDING * 2.0
    var scale := minf(usable / span_x, usable / span_y)
    var drawn_width := span_x * scale
    var drawn_height := span_y * scale
    var offset_x := (SVG_SIZE - drawn_width) * 0.5
    var offset_y := (SVG_SIZE - drawn_height) * 0.5

    var commands := PackedStringArray()
    _append_svg_rings(
        geometry.get("coordinates", []), bounds[0], bounds[3],
        scale, offset_x, offset_y, commands
    )
    if commands.is_empty():
        return ""
    var path_data := "".join(commands)
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">' +
        '<path d="' + path_data + '" fill="currentColor" fill-rule="evenodd" stroke="currentColor" stroke-width="0.5" stroke-linejoin="round"/></svg>'
    )


func _is_position(value: Variant) -> bool:
    if not value is Array or value.size() < 2:
        return false
    var x_type := typeof(value[0])
    var y_type := typeof(value[1])
    return (x_type == TYPE_FLOAT or x_type == TYPE_INT) and (y_type == TYPE_FLOAT or y_type == TYPE_INT)


func _collect_bounds(value: Variant, bounds: Array) -> void:
    if _is_position(value):
        var x := float(value[0])
        var y := float(value[1])
        bounds[0] = minf(bounds[0], x)
        bounds[1] = maxf(bounds[1], x)
        bounds[2] = minf(bounds[2], y)
        bounds[3] = maxf(bounds[3], y)
        return
    if value is Array:
        for child in value:
            _collect_bounds(child, bounds)


func _append_svg_rings(value: Variant, min_x: float, max_y: float, scale: float,
        offset_x: float, offset_y: float, commands: PackedStringArray) -> void:
    if not value is Array or value.is_empty():
        return
    if _is_position(value[0]):
        for index in range(value.size()):
            var point = value[index]
            var x := offset_x + (float(point[0]) - min_x) * scale
            var y := offset_y + (max_y - float(point[1])) * scale
            commands.append(("M" if index == 0 else "L") + String.num(x, 3) + "," + String.num(y, 3))
        commands.append("Z")
        return
    for child in value:
        _append_svg_rings(child, min_x, max_y, scale, offset_x, offset_y, commands)
