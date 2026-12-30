import json

from tools.benchmark_country_assets import measure, percentile, run_benchmark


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
    assert report["profiles"]["low"]["geometry_count"] == 2
    assert report["profiles"]["low"]["render_all_country_svgs"]["countries_per_second_at_median"] > 0
