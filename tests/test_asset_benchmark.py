import json

from tools.benchmark_country_assets import (
    geometry_complexity,
    measure,
    percentile,
    run_benchmark,
)


def test_percentile_is_deterministic():
    assert percentile([4.0, 1.0, 3.0, 2.0], 0.5) == 3.0
    assert percentile([], 0.95) == 0.0


def test_measure_reports_consistent_statistics():
    result = measure(lambda: sum(range(10)), 3)
    assert result["iterations"] == 3
    assert 0 <= result["min_ms"] <= result["median_ms"] <= result["max_ms"]
    assert result["mean_ms"] >= 0
    assert result["p95_ms"] >= result["min_ms"]


def test_benchmark_uses_fixture_snapshot(tmp_path):
    data = tmp_path / "assets"
    data.mkdir()
    (data / "countries.json").write_text(json.dumps({
        "countries": [{"id": "TST"}, {"id": "ISL"}]
    }), encoding="utf-8")
    polygon = {"type": "Polygon", "coordinates": [
        [[0, 0], [0, 1], [1, 1], [1, 0], [0, 0]]
    ]}
    for profile in ("low", "medium", "high"):
        (data / f"geometry_{profile}.json").write_text(json.dumps({
            "geometries": {"TST": polygon, "ISL": polygon}
        }), encoding="utf-8")
    report = run_benchmark(data, 3)
    assert report["country_count"] == 2
    assert set(report["profiles"]) == {"low", "medium", "high"}
    low = report["profiles"]["low"]
    assert low["geometry_count"] == 2
    assert low["render_all_country_svgs"]["countries_per_second_at_median"] > 0
    assert low["geometry_complexity_totals"] == {
        "positions": 10, "rings": 2, "polygons": 2
    }
    assert low["geometry_complexity_per_country"]["positions"]["median"] == 5
    assert low["svg_bytes_all_countries"] > 0
    assert set(low["svg_stage_diagnostics_ms_all_countries"]) == {
        "bounds_and_coordinate_collection_ms",
        "path_construction_ms",
        "xml_serialization_ms",
    }
    assert all(value >= 0 for value in low["svg_stage_diagnostics_ms_all_countries"].values())


def test_geometry_complexity_counts_polygon_and_multipolygon():
    polygon = {
        "type": "Polygon",
        "coordinates": [[[0, 0], [0, 1], [1, 1], [0, 0]]],
    }
    multipolygon = {
        "type": "MultiPolygon",
        "coordinates": [
            [[[0, 0], [0, 1], [1, 1], [0, 0]]],
            [[[2, 2], [2, 3], [3, 3], [2, 2]]],
        ],
    }
    assert geometry_complexity(polygon) == {
        "positions": 4, "rings": 1, "polygons": 1
    }
    assert geometry_complexity(multipolygon) == {
        "positions": 8, "rings": 2, "polygons": 2
    }
