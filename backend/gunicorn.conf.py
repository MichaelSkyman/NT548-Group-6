"""Cấu hình gunicorn. gunicorn tự đọc file này trong thư mục làm việc."""

import glob
import os

bind = "0.0.0.0:8000"
workers = 2
# Nhiều thread: khi DB chết, /api/health chờ tới 10 giây (DB_CONNECT_TIMEOUT). Phải còn thread rảnh
# trả /api/live, nếu không liveness thất bại và pod bị restart oan.
worker_class = "gthread"
threads = 4
accesslog = "-"

# Mỗi worker ghi bộ đếm Prometheus vào file trong thư mục này. Phải đặt biến, tạo thư mục và xoá
# file cũ TRƯỚC khi prometheus_client được import: /tmp là emptyDir nên file cũ còn lại sau khi
# container restart.
metrics_dir = os.environ.setdefault("PROMETHEUS_MULTIPROC_DIR", "/tmp/prometheus")
os.makedirs(metrics_dir, exist_ok=True)
for stale_file in glob.glob(os.path.join(metrics_dir, "*.db")):
    os.remove(stale_file)


def child_exit(server, worker):
    from prometheus_client import multiprocess

    multiprocess.mark_process_dead(worker.pid)
