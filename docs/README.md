# Hướng dẫn tài liệu

Bắt đầu từ [README dự án](../README.md) để xem kiến trúc, cấu trúc thư mục, cách chạy bằng Compose, Kubernetes ở máy, EKS, CI/CD, chi phí và xử lý sự cố.

Cần hiểu sâu cách repo hoạt động (để làm slide, thuyết trình): đọc [GIAI_THICH_REPO.md](GIAI_THICH_REPO.md). Tài liệu giải thích từng thư mục, các đoạn code chính, luồng deploy, bảo mật, kết quả kiểm chứng và câu hỏi hay gặp khi bảo vệ.

| Nội dung | Tài liệu |
|---|---|
| API Flask, cấu hình, chạy và kiểm thử backend | [backend/README.md](../backend/README.md) |
| Schema PostgreSQL, migration, seed, tài khoản Admin | [backend/database/README.md](../backend/database/README.md) |
| Giao diện React, lệnh phát triển và build | [frontend/README.md](../frontend/README.md) |
| Helm chart và các file values (local, kind, EKS) | [k8s/helm-chart/README.md](../k8s/helm-chart/README.md) |
| Cụm Kubernetes ở máy (kind) và giám sát Prometheus/Grafana | [README dự án, mục 2](../README.md#2-chạy-trên-kubernetes-ở-máy-kind-docker-desktop) |
| Terraform, state và tài nguyên AWS | [infra/README.md](../infra/README.md) |
| Lịch sử hòa giải database giữa các nhánh | [database-integration-review.md](database-integration-review.md) |

## Trạng thái xác minh

Xem khung **Trạng thái kiểm chứng** ở đầu [README dự án](../README.md). Mỗi Pull Request và mỗi lần push lên `main` đều chạy CI (`.github/workflows/ci-test-build-scan.yml`): pytest với PostgreSQL thật, lint và build frontend, build image, kiểm Terraform, Helm, script, Compose, dựng cụm kind để chạy smoke test, quét bảo mật.

## Trình tự đọc theo mục tiêu

1. Muốn chạy nhanh toàn hệ thống: [Docker Compose](../README.md#1-chạy-local-bằng-docker-compose-nhanh-nhất).
2. Muốn phát triển API: [backend/README.md](../backend/README.md), sau đó xem [database/README.md](../backend/database/README.md).
3. Muốn phát triển UI: [frontend/README.md](../frontend/README.md).
4. Muốn thử trên Kubernetes mà không tốn tiền: [Kubernetes ở máy](../README.md#2-chạy-trên-kubernetes-ở-máy-kind-docker-desktop).
5. Muốn triển khai lên cloud: [AWS EKS](../README.md#3-triển-khai-lên-aws-eks).
