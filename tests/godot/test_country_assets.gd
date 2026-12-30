extends SceneTree
## Run inside a Godot project that includes addons/town_country_asset/runtime/country_assets.gd:
## godot --headless --path . --script tests/godot/test_country_assets.gd

const CountryAssetsScript = preload("res://addons/town_country_asset/runtime/country_assets.gd")
const TEST_ROOT := "user://town_country_asset_svg_test"


func _initialize() -> void:
    call_deferred("_run")


func _run() -> void:
    var absolute_root := ProjectSettings.globalize_path(TEST_ROOT)
    DirAccess.make_dir_recursive_absolute(absolute_root)

    var countries := {
        "schema_version": 1,
        "countries": [
            {"id": "TST", "iso3": "TST", "name": "Testland", "aliases": ["Test Republic"],
             "source_attributes": {"nested": {"value": 7}}, "regions": ["Test Region"]},
            {"id": "ISL", "iso3": "ISL", "name": "Islandia", "aliases": [],
             "source_attributes": {}, "regions": ["Test Region", "Islands"]},
        ],
    }
    _write_json(TEST_ROOT.path_join("countries.json"), countries)

    var polygon := {
        "type": "Polygon",
        "coordinates": [
            [[0, 0], [0, 10], [10, 10], [10, 0], [0, 0]],
            [[2, 2], [8, 2], [8, 8], [2, 8], [2, 2]],
        ],
    }
    var multipolygon := {
        "type": "MultiPolygon",
        "coordinates": [
            [[[20, 0], [20, 1], [21, 1], [21, 0], [20, 0]]],
            [[[30, 0], [30, 1], [31, 1], [31, 0], [30, 0]]],
        ],
    }
    for profile in ["low", "medium", "high"]:
        _write_json(TEST_ROOT.path_join("geometry_%s.json" % profile), {
            "schema_version": 1,
            "profile": profile,
            "geometries": {"TST": polygon, "ISL": multipolygon},
        })

    var assets = CountryAssetsScript.new(TEST_ROOT)
    assert(assets.get_country("TST").get("name") == "Testland")
    assert(assets.get_country(" test republic ").get("id") == "TST")
    assert(assets.get_country("testland").get("id") == "TST")
    assert(assets.get_country("missing").is_empty())

    var country_copy: Dictionary = assets.get_country("TST")
    country_copy["name"] = "Mutated"
    assert(assets.get_country("TST").get("name") == "Testland")

    var attributes: Dictionary = assets.get_all_attributes("TST")
    attributes["nested"]["value"] = 99
    assert(assets.get_all_attributes("TST")["nested"]["value"] == 7)

    var region_countries: Array = assets.get_countries_by_region("Test Region")
    assert(region_countries.size() == 2)
    assert(region_countries[0].get("id") == "TST")
    region_countries[0]["name"] = "Mutated"
    assert(assets.get_country("TST").get("name") == "Testland")
    assert(assets.get_countries_by_region("missing").is_empty())

    var polygon_geometry: Dictionary = assets.get_geometry("TST", "low")
    assert(polygon_geometry.get("type") == "Polygon")
    polygon_geometry["type"] = "Mutated"
    assert(assets.get_geometry("TST", "low").get("type") == "Polygon")
    assert(assets.get_geometry("ISL", "high").get("type") == "MultiPolygon")

    var polygon_svg := assets.get_country_svg("TST", "medium")
    assert(not polygon_svg.is_empty())
    assert(polygon_svg.contains('viewBox="0 0 512 512"'))
    assert(polygon_svg.contains('fill-rule="evenodd"'))
    assert(polygon_svg.count("M") == 2)
    var multipart_svg := assets.get_country_svg("ISL", "low")
    assert(not multipart_svg.is_empty())
    assert(multipart_svg.count("M") == 2)
    assert(assets.get_country_svg("missing").is_empty())
    assert(assets.get_country_svg("TST", "invalid").is_empty())

    print("CountryAssets runtime and SVG tests passed.")
    quit(0)


func _write_json(relative_path: String, value: Dictionary) -> void:
    var file := FileAccess.open(relative_path, FileAccess.WRITE)
    assert(file != null, "Could not write test fixture: " + relative_path)
    file.store_string(JSON.stringify(value))
    file.close()
