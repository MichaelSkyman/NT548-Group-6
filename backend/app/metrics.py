"""Chỉ số Prometheus của backend, xuất ở /metrics.

/metrics cố ý không nằm dưới /api: Ingress/ALB chỉ đưa /api vào backend nên endpoint này không lộ
ra ngoài. gunicorn chạy nhiều worker, mỗi worker giữ bộ đếm riêng; khi có PROMETHEUS_MULTIPROC_DIR
(xem gunicorn.conf.py) thì /metrics cộng dồn số liệu của mọi worker.
"""

import os
import time

from flask import Response, g, request
from prometheus_client import (
    CONTENT_TYPE_LATEST,
    REGISTRY,
    CollectorRegistry,
    Counter,
    Histogram,
    generate_latest,
    multiprocess,
)

HTTP_REQUESTS = Counter(
    "http_requests_total", "HTTP requests handled", ["method", "endpoint", "status"]
)
HTTP_DURATION = Histogram(
    "http_request_duration_seconds", "HTTP request duration", ["method", "endpoint"]
)
QUIZ_SUBMISSIONS = Counter("quiz_submissions_total", "Quiz attempts graded successfully")

# Method và đường dẫn do client tự đặt, nên chỉ giữ một tập giá trị hữu hạn làm nhãn.
KNOWN_METHODS = {"GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"}
METRICS_PATH = "/metrics"


def init_metrics(app):
    app.add_url_rule(METRICS_PATH, "metrics", render_metrics)
    app.before_request(_start_timer)
    app.after_request(_record_request)


def render_metrics():
    registry = REGISTRY
    if os.environ.get("PROMETHEUS_MULTIPROC_DIR"):
        registry = CollectorRegistry()
        multiprocess.MultiProcessCollector(registry)
    return Response(generate_latest(registry), content_type=CONTENT_TYPE_LATEST)


def _start_timer():
    g.request_started = time.perf_counter()


def _record_request(response):
    # Không đếm chính các lần Prometheus scrape.
    if request.path == METRICS_PATH:
        return response
    # Mẫu route (ví dụ /api/topics/<string:slug>), không phải đường dẫn thật.
    endpoint = request.url_rule.rule if request.url_rule else "unmatched"
    method = request.method if request.method in KNOWN_METHODS else "OTHER"
    HTTP_REQUESTS.labels(method, endpoint, str(response.status_code)).inc()
    started = g.get("request_started")
    if started is not None:
        HTTP_DURATION.labels(method, endpoint).observe(time.perf_counter() - started)
    return response
