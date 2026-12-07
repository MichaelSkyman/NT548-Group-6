FROM python:3.12-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
# Vá các gói hệ thống đã có bản sửa mà image gốc chưa kịp cập nhật (Trivy báo HIGH)
RUN apt-get update && apt-get upgrade -y --no-install-recommends \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app ./app
COPY database ./database
COPY migrations ./migrations
COPY alembic.ini gunicorn.conf.py run.py seed.py ./
RUN useradd --uid 10001 --create-home appuser
USER 10001
EXPOSE 8000
# bind, số worker và hook Prometheus nằm trong gunicorn.conf.py
CMD ["gunicorn", "run:app"]
