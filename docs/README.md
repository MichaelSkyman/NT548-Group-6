# Hướng dẫn tài liệu

Tài liệu này áp dụng cho nhánh `develop`. Bắt đầu từ [README dự án](../README.md) để xem kiến trúc, cách chạy bằng Compose, Kubernetes local, EKS, CI/CD, chi phí và xử lý sự cố.

| Nội dung | Tài liệu |
|---|---|
| API Flask, cấu hình, chạy và kiểm thử backend | [backend/README.md](../backend/README.md) |
| Schema PostgreSQL, migration, seed, tài khoản Admin | [backend/database/README.md](../backend/database/README.md) |
| Giao diện React, lệnh phát triển và build | [frontend/README.md](../frontend/README.md) |
| Helm chart và cấu hình local/EKS | [charts/devops-app](../charts/devops-app/README.md) |
| Terraform, state và tài nguyên AWS | [infra/README.md](../infra/README.md) |
| Lịch sử hòa giải database giữa các nhánh | [database-integration-review.md](database-integration-review.md) |

## Trạng thái xác minh

- Backend: 29 test đạt trên máy Windows/Python 3.12; 12 test PostgreSQL bị skip vì chưa có `TEST_DATABASE_URL`. Coverage của lần chạy này là 77%.
- Frontend: `npm run lint` và `npm run build` đạt.
- Docker, Helm, Terraform và triển khai AWS cần chạy ở môi trường có các công cụ và quyền tương ứng. README dự án mô tả các bước CI và triển khai; không xem các bước chưa chạy là đã được xác nhận.

## Trình tự đọc theo mục tiêu

1. Muốn chạy nhanh toàn hệ thống: [Docker Compose](../README.md#1-chạy-local-bằng-docker-compose-nhanh-nhất).
2. Muốn phát triển API: [backend/README.md](../backend/README.md), sau đó xem [database/README.md](../backend/database/README.md).
3. Muốn phát triển UI: [frontend/README.md](../frontend/README.md).
4. Muốn triển khai: [Kubernetes local](../README.md#2-chạy-trên-kubernetes-local-docker-desktop-bằng-helm) hoặc [AWS EKS](../README.md#3-triển-khai-lên-aws-eks).
