import runpy
from pathlib import Path

from prometheus_client import REGISTRY

GUNICORN_CONFIG = Path(__file__).resolve().parents[1] / "gunicorn.conf.py"
TOPIC_ROUTE = "/api/topics/<string:slug>"


def sample(name, **labels):
    return REGISTRY.get_sample_value(name, labels) or 0.0


def requests_total(endpoint, status, method="GET"):
    return sample("http_requests_total", method=method, endpoint=endpoint, status=status)


def test_metrics_endpoint_exposes_request_counters(client):
    before = requests_total("/api/live", "200")
    client.get("/api/live")

    response = client.get("/metrics")

    assert response.status_code == 200
    assert response.content_type.startswith("text/plain")
    assert "http_requests_total" in response.get_data(as_text=True)
    assert "http_request_duration_seconds_bucket" in response.get_data(as_text=True)
    assert requests_total("/api/live", "200") == before + 1


def test_metrics_is_not_served_under_api(client):
    assert client.get("/api/metrics").status_code == 404


def test_endpoint_label_is_the_route_pattern_not_the_real_path(client):
    found = requests_total(TOPIC_ROUTE, "200")
    missing = requests_total(TOPIC_ROUTE, "404")

    client.get("/api/topics/docker")
    client.get("/api/topics/no-such-topic")

    assert requests_total(TOPIC_ROUTE, "200") == found + 1
    assert requests_total(TOPIC_ROUTE, "404") == missing + 1
    body = client.get("/metrics").get_data(as_text=True)
    assert "no-such-topic" not in body
    assert "/api/topics/docker" not in body


def test_unknown_paths_and_methods_do_not_create_new_series(client):
    before = requests_total("unmatched", "404", method="OTHER")

    client.open("/random/one", method="BREW")
    client.open("/random/two", method="WHEN")

    assert requests_total("unmatched", "404", method="OTHER") == before + 2


def test_scrapes_are_not_counted(client):
    client.get("/metrics")
    client.get("/metrics")
    assert 'endpoint="/metrics"' not in client.get("/metrics").get_data(as_text=True)


def test_only_successful_quiz_submissions_are_counted(client):
    before = sample("quiz_submissions_total")

    quiz = client.get("/api/quiz/docker").get_json()
    client.post("/api/quiz/submit", json={"quiz_token": "tampered", "answers": {}})
    assert sample("quiz_submissions_total") == before

    client.post("/api/quiz/submit", json={"quiz_token": quiz["quiz_token"], "answers": {}})
    assert sample("quiz_submissions_total") == before + 1


def test_gunicorn_config_clears_stale_metric_files(tmp_path, monkeypatch):
    metrics_dir = tmp_path / "prometheus"
    metrics_dir.mkdir()
    (metrics_dir / "counter_999.db").write_bytes(b"stale")
    monkeypatch.setenv("PROMETHEUS_MULTIPROC_DIR", str(metrics_dir))

    config = runpy.run_path(str(GUNICORN_CONFIG))

    assert list(metrics_dir.iterdir()) == []
    assert config["workers"] == 2
    assert config["bind"] == "0.0.0.0:8000"
