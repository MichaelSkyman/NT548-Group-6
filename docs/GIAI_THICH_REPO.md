# Giải thích repo: DevOps Learning Platform trên AWS EKS

Tài liệu này giải thích repo hoạt động thế nào, từng thư mục làm gì và những đoạn code quan trọng, để làm slide và trả lời câu hỏi khi thuyết trình. Số liệu và tên file lấy từ code trên nhánh `main` (commit `5d7f410`, ngày 17/12/2026).

Mục lục:

1. [Tóm tắt trong một phút](#1-tóm-tắt-trong-một-phút)
2. [Ứng dụng làm gì](#2-ứng-dụng-làm-gì)
3. [Kiến trúc và đường đi của một request](#3-kiến-trúc-và-đường-đi-của-một-request)
4. [Bản đồ thư mục](#4-bản-đồ-thư-mục)
5. [backend/: API Flask](#5-backend-api-flask)
6. [frontend/: giao diện React](#6-frontend-giao-diện-react)
7. [compose.yaml và docker-compose/: chạy nhanh bằng Docker Compose](#7-composeyaml-và-docker-compose-chạy-nhanh-bằng-docker-compose)
8. [k8s/helm-chart/: đóng gói ứng dụng cho Kubernetes](#8-k8shelm-chart-đóng-gói-ứng-dụng-cho-kubernetes)
9. [k8s/local-cluster/: cụm Kubernetes trên máy để test](#9-k8slocal-cluster-cụm-kubernetes-trên-máy-để-test)
10. [k8s/monitoring/: Prometheus và Grafana](#10-k8smonitoring-prometheus-và-grafana)
11. [infra/: hạ tầng AWS bằng Terraform](#11-infra-hạ-tầng-aws-bằng-terraform)
12. [scripts/: tự động hoá các thao tác](#12-scripts-tự-động-hoá-các-thao-tác)
13. [.github/workflows/: CI/CD](#13-githubworkflows-cicd)
14. [Quy trình triển khai lên EKS từ đầu đến cuối](#14-quy-trình-triển-khai-lên-eks-từ-đầu-đến-cuối)
15. [Bảo mật: tổng hợp theo từng lớp](#15-bảo-mật-tổng-hợp-theo-từng-lớp)
16. [Chi phí](#16-chi-phí)
17. [Kết quả đã kiểm chứng trên EKS](#17-kết-quả-đã-kiểm-chứng-trên-eks)
18. [Giới hạn hiện tại](#18-giới-hạn-hiện-tại)
19. [Gợi ý dàn slide](#19-gợi-ý-dàn-slide)
20. [Câu hỏi hay gặp khi bảo vệ](#20-câu-hỏi-hay-gặp-khi-bảo-vệ)

---

## 1. Tóm tắt trong một phút

- **Sản phẩm:** một trang web học DevOps. Người học đọc bài (Docker, Kubernetes, Jenkins, Terraform, GitHub Actions) và làm quiz. Admin đăng nhập để thêm, sửa, xoá chủ đề và câu hỏi.
- **Ứng dụng 3 tầng:** React (giao diện) → Flask (API) → PostgreSQL (dữ liệu).
- **Chạy trên AWS:** Terraform tạo VPC, cụm EKS, RDS PostgreSQL, ECR. Helm cài ứng dụng lên EKS. Người dùng vào qua Application Load Balancer (ALB).
- **Tự động hoá:** CI trên GitHub Actions kiểm 11 job cho mỗi thay đổi (test, build, quét bảo mật, dựng cụm Kubernetes thật để test). CD build image, đẩy lên ECR rồi `helm upgrade`.
- **Vận hành:** tự tăng số pod theo tải (HPA), cập nhật không gián đoạn, tự rollback khi bản mới lỗi, NetworkPolicy chặn truy cập lạ, Prometheus và Grafana để giám sát.
- **Chi phí:** khoảng 0,24 USD/giờ khi bật; dựng lên khi cần và xoá hết sau mỗi buổi bằng script.

---

## 2. Ứng dụng làm gì

Có hai loại người dùng:

| Người dùng | Làm được gì | Cần đăng nhập? |
|---|---|---|
| **Guest** (người học) | Xem danh sách chủ đề, đọc bài học (Markdown, có video YouTube), làm quiz và xem điểm, đáp án, giải thích | Không |
| **Admin** | Xem dashboard thống kê; thêm, sửa, xoá chủ đề và câu hỏi (kể cả nhập nhiều câu một lúc); xem trang Kiến trúc và System Status | Có (JWT) |

Dữ liệu mẫu (`backend/database/seed_data.json`): 5 chủ đề, mỗi chủ đề 8 câu hỏi, tổng 40 câu.

---

## 3. Kiến trúc và đường đi của một request

### 3.1. Trên AWS

```mermaid
flowchart LR
  U[Người dùng<br/>trình duyệt] -->|HTTP :80| ALB[Application Load Balancer<br/>public subnet]
  subgraph VPC 10.0.0.0/16
    ALB -->|/api/*| BE[Pod backend<br/>Flask + gunicorn :8000]
    ALB -->|/*| FE[Pod frontend<br/>nginx :8080]
    BE -->|5432, TLS verify-full| RDS[(RDS PostgreSQL<br/>private DB subnet)]
  end
  GH[GitHub Actions] -->|push image| ECR[(ECR)]
  ECR -->|pull image| BE
  ECR -->|pull image| FE
  SM[(Secrets Manager)] -->|External Secrets Operator<br/>tạo Secret app-secrets| BE
```

- ALB nằm ở **public subnet**, là cửa duy nhất từ Internet vào.
- Pod backend và frontend chạy trên 2-3 node EC2 ở **private app subnet** (không có IP public). Cluster Autoscaler thêm node thứ 3 khi pod hết chỗ.
- Bí mật (mật khẩu DB, khoá JWT, tài khoản admin) nằm trong **AWS Secrets Manager**, được đồng bộ vào cụm thành Secret `app-secrets`.
- RDS nằm ở **private DB subnet**, chỉ nhận kết nối cổng 5432 từ dải app subnet.
- Node ra Internet (kéo image, gọi API AWS) qua **NAT Gateway**.

### 3.2. Một request đi như thế nào

Ví dụ người học mở `http://<địa-chỉ-ALB>/topics/docker` rồi trang gọi `GET /api/topics/docker`:

1. Trình duyệt gửi `GET /topics/docker` tới ALB.
2. ALB đọc **Ingress** (do Helm tạo): đường dẫn không bắt đầu bằng `/api` nên chuyển cho pod frontend.
3. nginx trong pod frontend không có file `/topics/docker`, nên trả `index.html` (cơ chế *SPA fallback*). React Router đọc URL và hiển thị trang chi tiết chủ đề.
4. Trang gọi `fetch('/api/topics/docker')`. Cùng địa chỉ ALB nên không vướng CORS.
5. ALB thấy đường dẫn bắt đầu bằng `/api`, chuyển cho một pod backend (ALB tự chia đều giữa các pod).
6. Flask chạy hàm `get_topic(slug)` → `TopicService` → `TopicRepository` → câu `SELECT` tới RDS.
7. Kết quả trả về dạng JSON, React vẽ bài học.

**Ý chính cho slide:** frontend và backend không gọi nhau trực tiếp. ALB (trên EKS), Traefik (trên kind) hoặc nginx proxy (trên Compose) làm nhiệm vụ chia đường theo `/api`. Vì thế cùng một image chạy được ở cả 3 môi trường.

### 3.3. Ba môi trường chạy

| Môi trường | Dùng để | Thành phần chia đường `/api` | Database | Lệnh |
|---|---|---|---|---|
| Docker Compose | Chạy nhanh trên máy, dev | nginx `proxy` (`docker-compose/nginx.conf`) | Container `postgres` | `docker compose up -d --build` |
| Cụm kind (máy hoặc CI) | Test Kubernetes thật, không tốn tiền | Traefik | Pod PostgreSQL trong cụm | `bash scripts/local-up.sh` |
| AWS EKS | Môi trường thật để demo | ALB (AWS Load Balancer Controller) | RDS | `bash scripts/deploy-eks.sh` |

---

## 4. Bản đồ thư mục

```
backend/              API Flask, database, migration, test
frontend/             Giao diện React + Vite, nginx phục vụ file tĩnh
compose.yaml          Chạy cả 3 tầng bằng Docker Compose
docker-compose/       nginx.conf: proxy giả lập ALB cho Compose
k8s/                  Mọi thứ chạy trên Kubernetes
  helm-chart/         Chart của ứng dụng (dùng cho kind và EKS)
  local-cluster/      Cụm kind trên máy: cấu hình cụm, CA tự ký, PostgreSQL
  monitoring/         Prometheus, Grafana, cảnh báo, dashboard
infra/                Terraform: VPC, EKS, RDS, ECR, IAM, Budget
  bootstrap/          Tạo S3 bucket chứa state Terraform (chạy một lần)
  modules/network/    Module mạng: VPC, subnet, NAT, route table
scripts/              Script bash: dựng, deploy, test, đo tải, dọn dẹp
.github/workflows/    ci-test-build-scan.yml (CI), cd-deploy-eks.yml (CD)
docs/                 Tài liệu
```

| Thư mục | Vai trò trong DevOps | Ai dùng |
|---|---|---|
| `backend/`, `frontend/` | **Code ứng dụng** và Dockerfile để đóng gói | Dev, CI, Docker |
| `compose.yaml`, `docker-compose/` | **Môi trường dev** một lệnh | Dev |
| `k8s/helm-chart/` | **Triển khai**: mô tả ứng dụng chạy trên Kubernetes | `local-up.sh`, `deploy-eks.sh`, CD |
| `k8s/local-cluster/` | **Môi trường test** giống EKS mà không tốn tiền | `local-up.sh`, CI job e2e |
| `k8s/monitoring/` | **Giám sát** | `setup-monitoring.sh` |
| `infra/` | **Hạ tầng dạng code** (IaC) | Người chạy Terraform |
| `scripts/` | **Tự động hoá vận hành** | Người vận hành, CI |
| `.github/workflows/` | **CI/CD** | GitHub Actions |

---

## 5. backend/: API Flask

### 5.1. Cấu trúc theo lớp

```
backend/
  run.py                 Tạo app: app = create_app()
  gunicorn.conf.py       Cấu hình server production (2 worker × 4 thread)
  seed.py                Nạp dữ liệu mẫu + tạo tài khoản admin
  app/
    __init__.py          create_app(): ghép mọi thứ lại
    config.py            Đọc biến môi trường (SECRET_KEY, QUIZ_SIZE...)
    routes/              Lớp HTTP: nhận request, trả JSON
      public.py          /api/topics, /api/quiz (không cần đăng nhập)
      admin.py           /api/admin/... (cần JWT)
      auth.py            login, logout, me
      health.py          /api/health, /api/live
    services/            Lớp nghiệp vụ: kiểm tra dữ liệu, chấm quiz, cấp token
    repositories.py      Lớp truy cập dữ liệu: các câu truy vấn SQLAlchemy
    metrics.py           Chỉ số Prometheus ở /metrics
    errors.py            ApiError: lỗi có mã HTTP
  database/
    models.py            3 bảng: topics, questions, admins
    connection.py        Tạo URL kết nối, TLS, pool
    __main__.py          CLI: python -m database migrate | seed | check | create-admin
    seed.py, seed_data.json   Dữ liệu mẫu
  migrations/            Alembic: lịch sử thay đổi schema
  tests/                 pytest
  Dockerfile             Image chạy API
  Dockerfile.database    Image công cụ database (chỉ dùng qua Compose profile tools)
```

Một request đi qua **route → service → repository → model**. Mỗi lớp chỉ làm một việc: route không viết SQL, repository không kiểm tra quyền. Nhờ vậy dễ test và dễ đọc.

### 5.2. `create_app()` ghép mọi thứ

File `app/__init__.py`:

1. Đọc cấu hình từ `Config`. Nếu chưa có URL database thì gọi `database_url()` để dựng URL từ `DB_HOST`, `DB_USERNAME`, `DB_PASSWORD`...
2. Bật CORS cho `/api/*` theo `ALLOWED_ORIGINS`.
3. Gắn SQLAlchemy, Flask-Migrate, JWT, metrics.
4. Đăng ký 2 blueprint: `public_bp` (`/api`) và `admin_bp` (`/api/admin`).
5. Đăng ký các bộ xử lý lỗi: mọi lỗi đều trả JSON `{"error": "..."}`. Lỗi database thì rollback và **không lộ chi tiết** ra ngoài, chỉ ghi log.

### 5.3. Danh sách API

| Method | Đường dẫn | Ai gọi | Làm gì |
|---|---|---|---|
| GET | `/api/topics` | Guest | Danh sách chủ đề |
| GET | `/api/topics/<slug>` | Guest | Một chủ đề (bài học Markdown, video) |
| GET | `/api/quiz/<slug>` | Guest | Lấy đề quiz + `quiz_token` |
| POST | `/api/quiz/submit` | Guest | Nộp bài, nhận điểm và đáp án |
| GET | `/api/health` | Kubernetes, ALB | Kiểm tra app **và** database (readiness) |
| GET | `/api/live` | Kubernetes | Kiểm tra process còn sống (liveness) |
| GET | `/metrics` | Prometheus | Chỉ số; không nằm dưới `/api` nên không lộ qua ALB |
| POST | `/api/admin/login` | Admin | Đăng nhập, nhận JWT |
| POST | `/api/admin/logout` | Admin | Đăng xuất (thu hồi mọi token) |
| GET | `/api/admin/me` | Admin | Kiểm tra token còn hợp lệ |
| GET | `/api/admin/dashboard` | Admin | Số chủ đề, số câu hỏi, chủ đề thiếu câu |
| GET/POST/PUT/DELETE | `/api/admin/topics[/<id>]` | Admin | CRUD chủ đề |
| GET/POST/PUT/DELETE | `/api/admin/questions[/<id>]` | Admin | CRUD câu hỏi |
| POST | `/api/admin/questions/bulk` | Admin | Thêm nhiều câu một lúc (sai một câu thì huỷ cả lô) |

### 5.4. Luồng quiz: chấm điểm không cần lưu trạng thái

Đây là đoạn code đáng trình bày nhất của backend (`app/services/quiz_service.py`).

**Bước 1: lấy đề** (`generate_quiz`)

```python
selected = random.sample(pool, min(current_app.config["QUIZ_SIZE"], len(pool)))
for question in selected:
    order = list(range(len(question.options)))
    random.shuffle(order)                       # xáo thứ tự đáp án
    token_questions.append({"id": question.id, "order": order,
                            "version": question.updated_at.isoformat()})
    public_questions.append({"id": question.id, "question_text": question.question_text,
                             "options": [question.options[i] for i in order]})
token = cls._serializer().dumps({"topic": topic.slug, "questions": token_questions})
```

- Chọn ngẫu nhiên tối đa `QUIZ_SIZE` câu (mặc định 15; mỗi chủ đề hiện có 8 câu nên lấy cả 8).
- Mỗi câu được **xáo thứ tự đáp án**.
- Gửi cho trình duyệt: câu hỏi và đáp án đã xáo. **Không gửi đáp án đúng.**
- Gửi kèm `quiz_token`: một chuỗi **ký bằng `SECRET_KEY`** (thư viện `itsdangerous`), chứa id câu, thứ tự đã xáo và "phiên bản" của câu (thời điểm sửa cuối).

**Bước 2: nộp bài** (`submit_quiz`)

```python
attempt = cls._serializer().loads(token, max_age=current_app.config["QUIZ_TOKEN_MAX_AGE"])
...
correct_option = order.index(question.correct_answer)   # vị trí đáp án đúng sau khi xáo
status = "correct" if submitted == correct_option else "incorrect"
```

- Kiểm chữ ký: token bị sửa thì báo "Invalid quiz token"; quá 1 giờ thì báo "Quiz attempt has expired".
- Đọc đáp án đúng **từ database**, đổi sang vị trí sau khi xáo rồi so với lựa chọn của người học.
- Câu đã bị admin sửa hoặc xoá sau khi phát đề (phiên bản khác) thì bỏ qua, không chấm sai oan.
- Trả về điểm, số câu đúng/sai/bỏ trống, và cho từng câu: đáp án đúng, lời giải thích.

**Vì sao thiết kế như vậy (ý cho slide):**

- **Không lưu phiên làm bài trong database hay trong bộ nhớ pod.** Mọi thông tin cần để chấm nằm trong token. Pod nào cũng chấm được vì mọi pod dùng chung `SECRET_KEY` (từ Secret `app-secrets`).
- Do đó lúc lấy đề và lúc nộp bài có thể rơi vào **hai pod khác nhau** mà vẫn đúng. Đây là điều kiện để **HPA tăng giảm pod thoải mái** và để rolling update không làm mất bài đang làm.
- Người học không gian lận được: token chỉ được ký, không mã hoá, nên đọc được nội dung, nhưng trong token không có đáp án đúng; sửa token thì chữ ký sai.

### 5.5. Đăng nhập admin bằng JWT và cách đăng xuất

File `app/services/auth_service.py`:

```python
token = create_access_token(identity=str(admin.id),
    additional_claims={"token_version": admin.token_version, "role": "admin"})
```

- Mật khẩu lưu dạng băm **scrypt** (`werkzeug`), tối thiểu 12 ký tự.
- JWT hết hạn sau 60 phút (`JWT_ACCESS_TOKEN_MINUTES`).
- Mỗi request admin gọi `current_admin()`: kiểm admin còn tồn tại, còn hoạt động, `role` là admin và **`token_version` trong token bằng giá trị trong database**.
- **Đăng xuất** tăng `token_version` thêm 1. Mọi token cũ của admin đó lập tức vô hiệu, dù chưa hết hạn.

Ý cho slide: JWT bình thường không thu hồi được trước khi hết hạn. Nhóm giải quyết bằng một cột số đếm thay vì phải lưu danh sách token bị cấm. Cách này cũng không cần trạng thái riêng trong pod nên vẫn chạy đúng khi có nhiều pod.

### 5.6. Health check: hai endpoint khác nhau

File `app/routes/health.py` và `app/services/health_service.py`:

| Endpoint | Kiểm gì | Kubernetes dùng cho | Khi lỗi thì |
|---|---|---|---|
| `/api/health` | Chạy `SELECT 1` tới database | **readinessProbe**, health check của ALB | Pod bị **ngừng nhận traffic** (không bị restart). Trả 503 |
| `/api/live` | Không chạm database, luôn trả 200 | **livenessProbe**, startupProbe | Pod bị **restart** |

Lý do tách: nếu liveness kiểm cả database thì khi database chập chờn, Kubernetes sẽ restart toàn bộ pod backend. Restart không sửa được database, chỉ làm sự cố nặng thêm.

`gunicorn.conf.py` dùng `worker_class = "gthread"` với 4 thread mỗi worker vì cùng lý do: khi database treo, `/api/health` có thể chờ tới 10 giây (`DB_CONNECT_TIMEOUT`); phải còn thread rảnh để trả lời `/api/live`, không thì pod bị restart oan.

### 5.7. Metrics cho Prometheus

File `app/metrics.py` xuất 3 chỉ số ở `/metrics`:

| Chỉ số | Loại | Ý nghĩa |
|---|---|---|
| `http_requests_total{method, endpoint, status}` | Counter | Số request theo route và mã trả về |
| `http_request_duration_seconds{method, endpoint}` | Histogram | Thời gian xử lý (để tính p50, p95) |
| `quiz_submissions_total` | Counter | Số lượt nộp quiz thành công |

Chi tiết đáng nói:

- Nhãn `endpoint` là **mẫu route** (ví dụ `/api/topics/<string:slug>`), không phải đường dẫn thật. Nếu dùng đường dẫn thật thì ai đó gửi URL ngẫu nhiên sẽ sinh vô số chuỗi số liệu và làm Prometheus quá tải.
- gunicorn chạy nhiều process, mỗi process có bộ đếm riêng. `PROMETHEUS_MULTIPROC_DIR` cho các process ghi ra file chung để `/metrics` cộng dồn đúng.

### 5.8. Database

**3 bảng** (`database/models.py`):

```mermaid
erDiagram
  topics ||--o{ questions : "có nhiều"
  topics {
    int id PK
    string name "duy nhất"
    string slug "duy nhất, a-z 0-9 -"
    text description
    text content "bài học Markdown"
    string video_url "YouTube, có thể trống"
  }
  questions {
    int id PK
    int topic_id FK "xoá topic thì xoá theo"
    text question_text
    jsonb options "2 đến 8 chuỗi"
    int correct_answer "chỉ số trong options"
    text explanation
  }
  admins {
    int id PK
    string username "duy nhất"
    string password_hash "scrypt"
    int token_version "tăng khi logout"
    bool is_active
  }
```

**Kiểm tra dữ liệu ở 2 tầng:** service kiểm trước (báo lỗi dễ hiểu), và PostgreSQL có ràng buộc `CHECK` để chặn dữ liệu sai dù ai ghi vào: slug đúng định dạng, `options` là mảng 2-8 chuỗi không rỗng, `correct_answer` nằm trong phạm vi, không trùng câu hỏi trong cùng chủ đề.

**Kết nối** (`database/connection.py`):

- Mật khẩu có ký tự đặc biệt vẫn đúng vì URL được dựng bằng `URL.create`, không ghép chuỗi.
- Trên EKS: `DB_SSLMODE=verify-full` và `DB_SSLROOTCERT=/certs/global-bundle.pem`. Kết nối tới RDS được mã hoá **và** kiểm chứng chỉ đúng là của RDS.
- `pool_pre_ping=True`: kiểm kết nối trước khi dùng, nên sau khi database khởi động lại thì app tự nối lại.

**Migration (Alembic):** chuỗi phiên bản `0001` → `0001_initial` → `0002_topic_video_url` → `0003_reconcile`. Bản `0003` gộp hai nhánh schema cũ của nhóm mà không mất dữ liệu. File `migrations/env.py` lấy khoá `pg_advisory_xact_lock(54800601)` trước khi chạy: nếu có 2 Job migrate chạy cùng lúc thì một Job phải chờ, không đụng nhau.

**Seed** (`database/seed.py`, `seed.py`):

- Chạy lại bao nhiêu lần cũng được (*idempotent*): chủ đề dùng `INSERT ... ON CONFLICT DO NOTHING` theo slug; câu hỏi chỉ thêm khi chưa có.
- Bài học mẫu chỉ được cập nhật nếu admin chưa sửa nó, nên không ghi đè nội dung admin đã chỉnh.
- Tài khoản admin chỉ được tạo khi có `ADMIN_PASSWORD`, và **không bao giờ đặt lại mật khẩu** của tài khoản đã có.
- Cũng dùng advisory lock (`54800602`) để hai Job seed không chạy chồng nhau.

### 5.9. Dockerfile của backend

```dockerfile
FROM python:3.12-slim
RUN apt-get update && apt-get upgrade -y ...     # vá gói hệ thống (Trivy báo HIGH)
COPY requirements.txt . && pip install ...       # cài thư viện trước để tận dụng cache
COPY app database migrations ...
RUN useradd --uid 10001 ... && USER 10001         # không chạy bằng root
CMD ["gunicorn", "run:app"]
```

Cùng một image dùng cho 3 việc: chạy API (`gunicorn`), Job migrate (`python -m database migrate`) và Job seed (`python seed.py`). Chỉ đổi lệnh chạy.

### 5.10. Test

39 hàm test pytest trong `backend/tests/`: API công khai, API admin, database, health, metrics. CI chạy chúng với PostgreSQL thật (service container), không chỉ SQLite.

---

## 6. frontend/: giao diện React

### 6.1. Công nghệ

React 19, React Router 7, Vite 8 (build), Tailwind CSS 3, `marked` (Markdown sang HTML) và `DOMPurify` (làm sạch HTML).

### 6.2. Các trang (`src/App.jsx`)

| Đường dẫn | Trang | Ghi chú |
|---|---|---|
| `/`, `/topics` | `TopicsPage` | Danh sách chủ đề, ô tìm kiếm |
| `/topics/:slug` | `TopicDetailPage` | 2 tab: Học tập (bài Markdown, mục lục, video) và Quiz |
| `/quiz/:slug` | `QuizPage` | Làm bài, thanh tiến độ, xem kết quả (`QuizResult`) |
| `/admin/login` | `LoginPage` | Đăng nhập |
| `/admin` | `DashboardPage` | Thống kê |
| `/admin/topics` | `TopicsAdminPage` | CRUD chủ đề |
| `/admin/questions` | `QuestionsAdminPage` | CRUD câu hỏi, nhập hàng loạt bằng JSON |
| `/admin/architecture` | `ArchitecturePage` | Mô tả kiến trúc EKS thật |
| `/admin/system-status` | `SystemStatusPage` | Gọi `/api/health` định kỳ, hiện trạng thái database |
| `*` | `NotFoundPage` | Trang 404 |

Các trang `/admin/*` được bọc trong `ProtectedRoute`.

### 6.3. Cách code được chia

```
src/
  api/client.js      MỌI lời gọi backend nằm ở đây (publicApi, adminApi)
  hooks/             Logic không có giao diện: useTopics, useQuizSession, useLogin...
  lib/               Hàm thuần: quiz.js (tính tiến độ), markdown.js, topicMeta.js
  components/        Thành phần dùng lại: ProtectedRoute, StateBlock, QuizResult...
  layouts/           Khung trang: GuestLayout (navbar, footer), AdminLayout (sidebar)
  pages/             Từng trang, chỉ lo hiển thị
```

- **`api/client.js`:** hàm `request()` dùng chung. Tự thêm `Authorization: Bearer <token>` cho API admin, gặp 401 thì xoá token, gặp lỗi thì đọc `{error}` từ backend để hiện cho người dùng.
- **`hooks/useQuizSession.js`:** giữ đề, câu trả lời `{questionId: optionIndex}`, và **giữ lại `quiz_token`** để gửi khi nộp bài.
- **`components/ProtectedRoute.jsx`:** chưa có token thì chuyển về `/admin/login`. Có token thì gọi `/api/admin/me` để chắc token còn hợp lệ rồi mới cho vào.
- **`lib/markdown.js`:** bài học do admin nhập và hiển thị công khai, nên HTML sinh từ Markdown phải qua `DOMPurify.sanitize` để chặn chèn script (XSS).

### 6.4. Dockerfile: build hai giai đoạn

```dockerfile
FROM node:20-alpine AS build        # giai đoạn 1: cài npm, build ra dist/
RUN npm ci && npm run build

FROM nginx:1.30.8-alpine-slim       # giai đoạn 2: chỉ chứa nginx + file tĩnh
USER 101                            # không chạy root, nên nghe cổng 8080
COPY --from=build /app/dist /usr/share/nginx/html
```

Image cuối không có Node, không có mã nguồn, nhỏ và ít lỗ hổng hơn.

### 6.5. `nginx.conf` của frontend

- `location = /healthz` trả `ok`: ALB và Kubernetes dùng để kiểm pod frontend.
- `location /assets/`: file build của Vite có hash trong tên, nên cache 1 năm (`immutable`).
- `location = /index.html`: `no-cache`, để sau mỗi lần deploy trình duyệt lấy bản mới.
- `location /` với `try_files $uri $uri/ /index.html`: **SPA fallback**. Thiếu dòng này thì tải lại trang ở `/topics/docker` sẽ bị 404.
- **nginx này không proxy `/api`.** Việc chia đường là của Ingress, nên container frontend chạy độc lập.
- `security-headers.conf`: thêm `Content-Security-Policy` (chỉ cho script từ chính trang, video từ YouTube...), `X-Frame-Options: DENY` (chống nhúng trang vào iframe), `X-Content-Type-Options: nosniff`.

### 6.6. Lúc dev

`vite.config.js` chạy ở cổng 3000 và chuyển mọi `/api` sang Flask ở `localhost:8000`, nên code frontend luôn gọi đường dẫn tương đối `/api/...`.

---

## 7. compose.yaml và docker-compose/: chạy nhanh bằng Docker Compose

`docker compose up -d --build` → mở `http://localhost:8080`. Cần file `.env` (chép từ `.env.example`).

```mermaid
flowchart LR
  P[postgres<br/>healthy] --> M[migrate<br/>chạy xong] --> S[seed<br/>chạy xong] --> B[backend<br/>healthy] --> X[proxy :8080]
  F[frontend<br/>healthy] --> X
```

- Thứ tự khởi động dùng `depends_on` với `condition`: `service_healthy` (chờ healthcheck đạt) và `service_completed_successfully` (chờ Job chạy xong không lỗi). Giống thứ tự Helm làm trên Kubernetes: migrate trước, seed sau.
- `migrate`, `seed` và `backend` dùng chung một image (khối `x-backend`), chỉ khác lệnh.
- Service `proxy` (`docker-compose/nginx.conf`) **giả lập ALB**: `/api` → `backend:8000`, còn lại → `frontend:8080`. Dùng `resolver 127.0.0.11` và biến trong `proxy_pass` để nginx không crash khi backend chưa lên.
- Biến bắt buộc viết dạng `${DB_PASSWORD:?Set DB_PASSWORD in .env}`: thiếu là Compose báo lỗi ngay, không chạy với mật khẩu rỗng.
- Cổng chỉ mở trên `127.0.0.1`, máy khác trong mạng không vào được.

---

## 8. k8s/helm-chart/: đóng gói ứng dụng cho Kubernetes

Helm là "trình quản lý gói" của Kubernetes. Chart `devops-app` gồm các **template** YAML có chỗ trống, và các file **values** điền chỗ trống cho từng môi trường.

### 8.1. Chart tạo ra những gì

| Tài nguyên | File template | Tác dụng |
|---|---|---|
| ConfigMap `app-config` | `configmap.yaml` | Biến môi trường không bí mật: `DB_HOST`, `QUIZ_SIZE`... |
| Service `postgres` (ExternalName) | `database-service.yaml` | Chỉ trên EKS: tên `postgres` trong cụm là bí danh DNS của RDS |
| Job `db-migrate` | `job-migrate.yaml` | Chạy migration **trước** khi cài hoặc nâng cấp |
| Deployment + Service `backend` | `backend.yaml` | Pod Flask, cổng 8000 |
| Deployment + Service `frontend` | `frontend.yaml` | Pod nginx, cổng 8080 (Service cổng 80) |
| Ingress `devops-app-ingress` | `ingress.yaml` | `/api` → backend, `/` → frontend |
| HPA `backend`, `frontend` | `hpa.yaml` | Tự tăng giảm 2-4 pod theo CPU |
| PDB `backend`, `frontend` | `pdb.yaml` | Luôn giữ ít nhất 1 pod khi drain node |
| NetworkPolicy `backend`, `frontend` | `networkpolicy.yaml` | Chỉ cho nguồn hợp lệ gọi vào pod |
| Job `db-seed` | `job-seed.yaml` | Nạp dữ liệu mẫu, tạo admin **sau** khi cài |

**Chart không chứa bí mật và không chứa database.** Secret `app-secrets` (mật khẩu DB, `SECRET_KEY`, `JWT_SECRET_KEY`, mật khẩu admin) có sẵn trước khi cài chart: ở local do script tạo bằng `kubectl`, trên EKS do External Secrets Operator tạo từ AWS Secrets Manager (mục 11.6). Nhờ vậy chart đưa lên GitHub công khai được.

### 8.2. Thứ tự Helm cài (Helm hook)

```mermaid
flowchart LR
  A["weight -10<br/>ConfigMap app-config<br/>Service postgres"] --> B["weight 0<br/>Job db-migrate"] --> C["Tài nguyên thường<br/>Deployment, Service,<br/>Ingress, HPA, PDB,<br/>NetworkPolicy"] --> D["weight 5<br/>Job db-seed"]
```

- `pre-install,pre-upgrade`: ConfigMap và Service `postgres` có weight -10 để có trước Job migrate (Job cần cấu hình và cần tên `postgres`).
- Migrate xong mới tạo pod mới. Pod mới không bao giờ chạy trên schema cũ.
- `post-install,post-upgrade`: seed chạy sau.
- `hook-delete-policy: hook-succeeded`: Job thành công thì xoá. Job lỗi được giữ lại để xem log.
- Mỗi Job có init container `wait-for-db` chạy `nc -z postgres 5432` lặp lại đến khi database mở cổng.

### 8.3. Pod backend được cấu hình thế nào (`backend.yaml`)

**Ba loại probe:**

| Probe | Đường dẫn | Ý nghĩa |
|---|---|---|
| `startupProbe` | `/api/live` | Chờ app khởi động, tối đa 60 giây (30 lần × 2 giây). Trong lúc này hai probe kia chưa chạy |
| `readinessProbe` | `/api/health` | Mỗi 5 giây. Lỗi thì pod bị gỡ khỏi Service, không nhận request |
| `livenessProbe` | `/api/live` | Mỗi 20 giây. Lỗi thì restart container |

**Cập nhật không gián đoạn (zero-downtime):**

- `RollingUpdate` với `maxSurge: 1, maxUnavailable: 0`: tạo pod mới, đợi nó sẵn sàng rồi mới xoá pod cũ.
- `preStop: sleep 15` và `terminationGracePeriodSeconds: 50`: khi pod bị xoá, Kubernetes gỡ nó khỏi Service và gửi tín hiệu dừng **cùng lúc**, nên ALB vẫn có thể gửi request tới trong vài giây. Pod ngủ 15 giây để phục vụ nốt rồi mới dừng.
- Trên EKS, namespace có nhãn `pod-readiness-gate-inject`: pod mới chỉ được tính là sẵn sàng khi **ALB đã thấy nó khoẻ**.
- `deregistration_delay` của ALB rút từ 300 xuống 30 giây cho khớp với thời gian sống của pod.
- Annotation `checksum/config`: đổi ConfigMap thì mã băm đổi, pod tự được tạo lại để nhận cấu hình mới.

**Sẵn sàng cao:**

- `topologySpreadConstraints`: trải pod đều theo AZ rồi theo node. Một AZ hoặc một node chết thì vẫn còn pod ở chỗ khác. Dùng `ScheduleAnyway` nên cụm 1 node vẫn chạy được.
- PDB `minAvailable: 1`: khi drain node để bảo trì, Kubernetes không được xoá pod cuối cùng.
- `revisionHistoryLimit: 5`: giữ 5 bản cũ để rollback.

**Bảo mật pod:**

- Chạy bằng user 10001 (`runAsNonRoot`), `seccompProfile: RuntimeDefault`.
- `readOnlyRootFilesystem: true`: không ghi được vào hệ thống file; chỉ `/tmp` là `emptyDir` 64 MiB.
- `allowPrivilegeEscalation: false`, bỏ mọi Linux capability.
- `automountServiceAccountToken: false`: app không gọi Kubernetes API nên pod không cần token. Kẻ chiếm được pod cũng không có token để điều khiển cụm.
- `nodeSelector: kubernetes.io/arch: amd64`: image build cho amd64.

**Tài nguyên:** backend xin 100m CPU, 256 MiB RAM; giới hạn 500m CPU, 512 MiB.

### 8.4. HPA (`hpa.yaml`)

```yaml
minReplicas: 2
maxReplicas: 4
averageUtilization: 70     # % CPU so với requests (100m)
```

- Cần `metrics-server` để đo CPU.
- HPA chỉ thêm **pod**. Trên EKS, pod hết chỗ thì nằm `Pending`, lúc đó **Cluster Autoscaler** thêm **node** (mục 11.3). Hai tầng này nối nhau: tải tăng → HPA thêm pod → thiếu chỗ → thêm node.
- Khi bật HPA, Deployment **bỏ trường `replicas`**, nếu không mỗi lần `helm upgrade` sẽ kéo số pod về 2.
- Trên kind, `values-kind.yaml` rút thời gian chờ giảm pod từ 300 xuống 60 giây cho kịp xem khi demo.

### 8.5. NetworkPolicy (`networkpolicy.yaml`)

```mermaid
flowchart LR
  ALB[ALB / Traefik] -->|8080| FE[frontend]
  ALB -->|8000| BE[backend]
  FE -->|8000| BE
  PROM[Prometheus<br/>namespace monitoring] -.->|8000, khi bật giám sát| BE
  X[Pod lạ] -.-x|bị chặn| BE
  X -.-x|bị chặn| FE
```

- Backend chỉ nhận từ pod frontend và từ nguồn trong `networkPolicy.ingressFrom`.
- Frontend chỉ nhận từ `ingressFrom`.
- `ingressFrom` khác nhau theo môi trường:
  - EKS: dải IP của 2 public subnet (`10.0.1.0/24`, `10.0.2.0/24`), nơi ALB đặt ENI. Không cho cả VPC, vì pod cũng có IP trong VPC.
  - kind và Docker Desktop: namespace `traefik`.
- Trên EKS, NetworkPolicy chỉ có tác dụng vì Terraform bật `enableNetworkPolicy` của VPC CNI.

### 8.6. Ingress (`ingress.yaml`)

- Hai rule: `/api` → Service `backend:8000`; `/` → Service `frontend:80`.
- Trên EKS, `ingressClassName: alb`: AWS Load Balancer Controller đọc Ingress và **tự tạo ALB** thật. `target-type: ip` nghĩa là ALB gửi thẳng tới IP pod, không qua node.
- Có ARN chứng chỉ ACM (`ingress.alb.certificateArn`) thì template tự thêm cổng 443 và chuyển HTTP sang HTTPS. Hiện chưa dùng vì nhóm không có tên miền.
- Template tự báo lỗi khi cấu hình sai, ví dụ bật `ingress.tls` (Traefik) trên ALB.

### 8.7. Các file values

| File | Dùng cho | Khác biệt chính |
|---|---|---|
| `values.yaml` | Mặc định chung | 2 replica, HPA 2-4, probe, bảo mật... |
| `values-kind.yaml` | Cụm kind | `DB_HOST=postgres`, không TLS, Traefik, toleration 60 giây để demo tự phục hồi khi tắt node |
| `values-local.yaml` | Docker Desktop Kubernetes | Giống kind |
| `values-eks.yaml` | EKS | `className: alb`, TLS tới RDS, image từ ECR, health check path cho ALB, NetworkPolicy theo CIDR public subnet |
| `ci-test-values/eks-values.yaml` | Chỉ CI | Giá trị giả để CI render và kiểm bản EKS mà không cần AWS |

`values-eks.yaml` cố ý để chỗ trống dạng `REPLACE_WITH_RDS_ENDPOINT`. `values.schema.json` có luật `"not": {"pattern": "REPLACE_WITH_"}`, nên quên ghi đè là Helm **từ chối cài**, không deploy ra bản hỏng. `deploy-eks.sh` điền giá trị thật bằng `--set` từ output Terraform.

### 8.8. Kiểm tra chart

- `helm lint` cho 3 môi trường.
- `helm-unittest`: 35 test trong `tests/` (thứ tự hook, Ingress, Job, workload, khác biệt giữa môi trường).
- `kubeconform`: kiểm YAML sinh ra đúng chuẩn API của Kubernetes.

---

## 9. k8s/local-cluster/: cụm Kubernetes trên máy để test

**Mục đích:** có một cụm Kubernetes **giống EKS** để test chart, NetworkPolicy, HPA, HTTPS mà không tốn tiền AWS. CI cũng dùng chính cụm này trong job "Kubernetes e2e".

| Thư mục | Nội dung | Thay cho gì trên AWS |
|---|---|---|
| `kind/cluster.yaml` | Cụm kind 1 control-plane + 2 worker, Kubernetes 1.35 (giống EKS). 2 worker gắn nhãn AZ `us-east-1a`, `us-east-1b`. Cổng máy 8088 (HTTP), 8443 (HTTPS) | Cụm EKS 2 node, 2 AZ |
| `kind/traefik-*.yaml` | Cấu hình Traefik làm Ingress controller | ALB |
| `kind/metrics-server-values.yaml` | metrics-server cho HPA | metrics-server trên EKS |
| `kind/cert-manager-values.yaml` | cert-manager tự cấp chứng chỉ | ACM |
| `https-local-ca/local-ca.yaml` | Tạo CA tự ký, rồi cấp chứng chỉ cho `devops.localhost` | Chứng chỉ ACM |
| `postgres/postgres.yaml` | PostgreSQL 1 pod + ổ đĩa 1 GiB + NetworkPolicy chỉ cho backend, migrate, seed vào | RDS + Security Group |

Vì sao dùng kind mà không dùng Kubernetes của Docker Desktop: Docker Desktop **không thực thi NetworkPolicy**, còn CNI mặc định của kind thì có. Traefik và PostgreSQL chạy trên control-plane, nên tắt một worker để thử tự phục hồi chỉ ảnh hưởng pod ứng dụng, giống EKS (ALB và RDS nằm ngoài node).

Lệnh: `bash scripts/local-up.sh` (thêm `--tls` để bật HTTPS ở `https://devops.localhost:8443`), xoá bằng `bash scripts/local-down.sh`.

---

## 10. k8s/monitoring/: Prometheus và Grafana

Cài bằng `bash scripts/setup-monitoring.sh --context <ctx>`. Dùng chart **kube-prometheus-stack**.

| File | Tác dụng |
|---|---|
| `values.yaml` | Cấu hình chart: tắt Alertmanager và các thành phần không cần, giữ số liệu 6 giờ, giới hạn RAM/CPU cho vừa cụm nhỏ, mật khẩu Grafana lấy từ Secret |
| `servicemonitor.yaml` | Bảo Prometheus đọc `/metrics` của Service `backend` mỗi 15 giây |
| `rules.yaml` | 3 cảnh báo (bảng dưới) |
| `dashboard.json` | Dashboard "DevOps App" 12 ô: request/giây, tỷ lệ lỗi 5xx, độ trễ p50/p95, số pod so với HPA, CPU, số lần restart, lượt nộp quiz, cảnh báo đang bật |
| `kustomization.yaml` | Gom các file trên; đóng dashboard thành ConfigMap nhãn `grafana_dashboard=1` để Grafana tự nạp |

| Cảnh báo | Điều kiện | Mức |
|---|---|---|
| `BackendHighErrorRate` | Hơn 5% request trả 5xx trong 1 phút (không tính probe) | critical |
| `BackendReplicasUnavailable` | Số pod sẵn sàng ít hơn số yêu cầu trong 1 phút | critical |
| `BackendHPAAtMax` | HPA chạm 4 pod trong 2 phút | warning |

Grafana không có Ingress, chỉ vào bằng `kubectl port-forward` (cổng 3000). Mật khẩu sinh ngẫu nhiên, lưu trong Secret `monitoring/grafana-admin`.

Hiện giám sát chỉ chạy trên kind: 2 node `t3.small` của EKS không đủ RAM cho cả ứng dụng lẫn Prometheus. Muốn chạy trên EKS thì đổi `node_instance_type = "t3.medium"`.

---

## 11. infra/: hạ tầng AWS bằng Terraform

### 11.1. Các file

| File | Tạo gì |
|---|---|
| `bootstrap/main.tf` | **S3 bucket** chứa state (bật versioning, mã hoá, chặn public). Chạy một lần, state của nó để ở máy |
| `backend.tf` | Bảo Terraform lưu state lên S3, khoá bằng file `.tflock` (`use_lockfile`), không cần DynamoDB |
| `provider.tf` | AWS provider `~> 5.0`, region, tag mặc định; suy ra 2 AZ từ region |
| `variables.tf`, `terraform.example.tfvars` | Biến: region, tên dự án, CIDR VPC, mật khẩu DB, email cảnh báo... |
| `main.tf` + `modules/network/` | VPC, subnet, Internet Gateway, NAT Gateway, route table |
| `eks.tf` | Cụm EKS + node group |
| `database.tf` | RDS PostgreSQL + Security Group |
| `ecr.tf` | 2 kho image ECR |
| `iam_alb_controller.tf` | IAM role cho AWS Load Balancer Controller (IRSA) |
| `iam_github_oidc.tf` | IAM role cho GitHub Actions (OIDC) |
| `iam_cluster_autoscaler.tf` | IAM role cho Cluster Autoscaler (IRSA), chỉ sửa được ASG của cụm này |
| `secrets_manager.tf` | Secret `nt548-group6/app` trong Secrets Manager (khoá sinh ngẫu nhiên) + IAM role cho External Secrets Operator (chỉ đọc đúng secret này) |
| `budget.tf` | Cảnh báo chi phí qua email |
| `outputs.tf` | Giá trị script cần: `rds_address`, `ecr_repository_urls`, `cluster_name`... (output role ARN và tên secret nằm ngay trong file `iam_*.tf`, `secrets_manager.tf`) |

**Vì sao có `bootstrap/` riêng:** stack chính cần bucket S3 để lưu state, nên không thể tự tạo bucket đó (bài toán con gà quả trứng). State để trên S3 thì cả nhóm dùng chung một bản, có khoá để hai người không apply cùng lúc.

### 11.2. Mạng (`modules/network/`)

```
VPC 10.0.0.0/16 (us-east-1)
├── AZ us-east-1a
│   ├── public      10.0.1.0/24   ALB, NAT Gateway
│   ├── private app 10.0.10.0/24  node EKS, pod
│   └── private db  10.0.20.0/24  RDS
└── AZ us-east-1b
    ├── public      10.0.2.0/24   ALB
    ├── private app 10.0.11.0/24  node EKS, pod
    └── private db  10.0.21.0/24  (subnet dự phòng cho RDS)
```

- Public subnet đi Internet qua Internet Gateway. Private subnet đi ra qua **1 NAT Gateway** (đặt ở 1a để tiết kiệm).
- Subnet có tag `kubernetes.io/role/elb = 1` để AWS Load Balancer Controller biết đặt ALB vào đâu.
- `main.tf` có các khối `moved`: khi nhóm chuyển code mạng vào module, Terraform hiểu đây là đổi chỗ trong code chứ không xoá rồi tạo lại hạ tầng.

### 11.3. EKS (`eks.tf`)

- Dùng module chính thức `terraform-aws-modules/eks/aws` `~> 20.0`.
- Kubernetes **1.35**: phiên bản 1.31 đã hết hỗ trợ chuẩn nên phí control plane gấp 6 lần (0,60 USD/giờ).
- Node group `standard-workers`: `t3.small`, AMI Amazon Linux 2023, **min 2, max 3, desired 2**, nằm ở private app subnet.
- **Cluster Autoscaler** (cài bằng `deploy-eks.sh`, chart 9.59.0, bản 1.35 khớp Kubernetes): thấy pod `Pending` vì thiếu CPU/RAM thì tăng desired của Auto Scaling Group (tối đa 3); node vắng việc khoảng 10 phút thì rút (tối thiểu 2). EKS tự gắn tag `k8s.io/cluster-autoscaler/...` cho ASG của managed node group, nên autoscaler tự tìm ra. Module EKS bỏ qua thay đổi `desired_size`, nên `terraform apply` không kéo số node về 2.
- Secret Kubernetes được mã hoá trong etcd bằng khoá KMS do module EKS tạo (mặc định `cluster_encryption_config = secrets`).
- Add-on `vpc-cni`:
  - `ENABLE_PREFIX_DELEGATION`: mỗi node nhận cả khối 16 IP, nên `t3.small` chạy được nhiều pod hơn mức mặc định 11. Kèm `maxPods: 58` cho kubelet.
  - `enableNetworkPolicy = "true"`: để NetworkPolicy trong chart có tác dụng.
- `enable_irsa = true`: tạo OIDC provider để pod nhận IAM role (xem 11.6).
- API server mở công khai, giới hạn được bằng `cluster_endpoint_public_access_cidrs`.

### 11.4. RDS (`database.tf`)

- PostgreSQL 15, `db.t3.micro`, ổ 20 GB `gp3`, **mã hoá lúc lưu** (`storage_encrypted`), backup giữ 1 ngày.
- `publicly_accessible = false`: không có IP public.
- Security Group chỉ mở cổng 5432 cho **dải IP private app subnet**.
- Single-AZ mặc định để tiết kiệm; bật `db_multi_az = true` để có bản dự phòng ở AZ khác.
- `deletion_protection = false`, `skip_final_snapshot = true`: môi trường học, cần `terraform destroy` được.

### 11.5. ECR (`ecr.tf`)

2 kho `nt548-group6/backend` và `nt548-group6/frontend`. `scan_on_push` để AWS quét lỗ hổng mỗi lần đẩy image. Lifecycle policy chỉ giữ 10 image mới nhất.

### 11.6. IAM: không có access key nào nằm trong cụm hay trên GitHub

**IRSA cho AWS Load Balancer Controller** (`iam_alb_controller.tf`): controller chạy trong pod nhưng phải gọi API AWS để tạo ALB. IRSA gắn IAM role vào ServiceAccount `kube-system/aws-load-balancer-controller`; pod đổi token của cụm lấy quyền AWS tạm thời.

**IRSA cho Cluster Autoscaler** (`iam_cluster_autoscaler.tf`): ServiceAccount `kube-system/cluster-autoscaler`, policy của module chỉ cho đổi số node của ASG có tag thuộc cụm này.

**Secrets Manager và External Secrets Operator** (`secrets_manager.tf`):

- Terraform tạo secret `nt548-group6/app` dạng JSON: `DB_USER`, `DB_PASSWORD` (từ `terraform.tfvars`), `SECRET_KEY`, `JWT_SECRET_KEY`, `ADMIN_PASSWORD` (sinh ngẫu nhiên bằng `random_password`), `ADMIN_USERNAME`. Mã hoá bằng KMS, mọi lần đọc có log CloudTrail.
- External Secrets Operator chạy ở namespace `external-secrets`, ServiceAccount có IRSA chỉ được `GetSecretValue`/`DescribeSecret` **đúng secret này**. `deploy-eks.sh` khai báo `SecretStore` và `ExternalSecret`; operator tạo Secret `app-secrets` rồi đồng bộ lại mỗi giờ.
- Pod ứng dụng không có quyền AWS nào. Không còn file bí mật trên máy người deploy (trước đây là `.env.k8s.eks`).
- Đổi giá trị trong Secrets Manager thì `app-secrets` tự cập nhật, nhưng pod đọc biến môi trường lúc khởi động nên cần `kubectl rollout restart`.
- `recovery_window_in_days = 0`: `terraform destroy` xoá ngay, lần `apply` sau tạo lại được cùng tên.

**OIDC cho GitHub Actions** (`iam_github_oidc.tf`): workflow CD đổi token do GitHub cấp lấy quyền AWS tạm thời.

- Trust policy chỉ chấp nhận `repo:MichaelSkyman/NT548-Group-6:ref:refs/heads/main` (so khớp tuyệt đối). Fork hay nhánh khác không assume được.
- Quyền tối thiểu: đẩy image vào đúng 2 kho ECR của dự án, và `eks:DescribeCluster`.
- Trong Kubernetes, role này được gắn `AmazonEKSEditPolicy` **chỉ trong namespace `devops-app`**, không phải admin toàn cụm.

### 11.7. Budget (`budget.tf`)

Ngân sách theo tháng, gửi email khi chi phí thật vượt 25% và 50%, hoặc khi AWS **dự báo** cuối tháng vượt 100%.

---

## 12. scripts/: tự động hoá các thao tác

| Script | Làm gì | Khi nào chạy |
|---|---|---|
| `preflight.sh` | Kiểm công cụ, đăng nhập AWS, file cấu hình, cụm đã ACTIVE chưa. Chỉ đọc | Trước `terraform apply` (`--stage apply`) và trước deploy |
| `deploy-eks.sh` | Deploy toàn bộ ứng dụng lên EKS (chi tiết ở mục 14) | Sau `terraform apply` |
| `teardown-eks.sh` | Xoá theo đúng thứ tự: Ingress → **chờ ALB biến mất** → gỡ controller → `terraform destroy` → kiểm tra còn sót gì | Cuối mỗi buổi |
| `aws-audit.sh` | Quét tài nguyên còn tính tiền (EKS, RDS, NAT, EIP, ALB...), ước lượng USD/giờ. Chỉ đọc | Trước và sau mỗi buổi |
| `local-up.sh` | Dựng cụm kind, build image, cài Traefik, metrics-server, PostgreSQL, chart, rồi smoke test | Test ở máy, CI |
| `local-down.sh` | Xoá cụm kind | Khi xong |
| `smoke-test.sh` | 19 kiểm tra qua địa chỉ công khai: trang chủ là app React, `/healthz`, `/api/live`, `/api/health` (database connected), danh sách chủ đề, lấy đề quiz (có `quiz_token`, **không lộ đáp án đúng**), SPA fallback, API lạ trả 404, API admin không token trả 401, đăng nhập admin, `/me`, dashboard, token giả bị từ chối | Sau mọi lần deploy, ở cả 3 môi trường |
| `netpol-test.sh` | Tạo pod tạm để thử: đường hợp lệ phải thông, pod lạ phải bị chặn (frontend → backend được; pod lạ → backend, pod lạ → postgres, frontend → postgres bị chặn) | Sau deploy |
| `loadtest.sh` | Chạy k6 (trong Docker) tạo tải, ghi lại số pod HPA, số node Ready và số pod Pending theo thời gian | Demo HPA và Cluster Autoscaler |
| `setup-monitoring.sh` | Cài Prometheus, Grafana, dashboard, cảnh báo; mở NetworkPolicy cho Prometheus | Khi cần giám sát |

**Vì sao teardown phải theo thứ tự:** ALB do controller tạo, không nằm trong state Terraform. Nếu chạy `terraform destroy` trước, ALB thành "mồ côi": vẫn tính tiền và chặn việc xoá VPC.

---

## 13. .github/workflows/: CI/CD

### 13.1. CI: `ci-test-build-scan.yml`

Chạy khi mở pull request, khi push lên `main`, hoặc bấm tay. 11 job chạy song song:

| Job | Kiểm gì |
|---|---|
| Backend (pytest, Python 3.12) | 39 test với PostgreSQL thật |
| Frontend (lint, build) | ESLint và `vite build` |
| Docker build × 2 | Build được image backend và frontend |
| Terraform × 2 (`infra`, `infra/bootstrap`) | `terraform fmt` và `validate` (không cần AWS) |
| Helm (lint, kubeconform) | `helm lint` 3 môi trường, 35 test helm-unittest, kubeconform |
| Shell scripts | `shellcheck` mọi script |
| Compose config | `docker compose config` hợp lệ |
| **Kubernetes e2e** | Dựng cụm kind thật bằng `local-up.sh`, chạy `netpol-test.sh`, chạy lại `local-up.sh --skip-build` (thử cài lần hai), rồi `smoke-test.sh`. Lỗi thì in log pod và event |
| Security scan | **gitleaks** (tìm mật khẩu, key lỡ commit) và **Trivy** (tìm lỗ hổng) |

`main` có quy tắc bắt buộc thay đổi phải đi qua pull request.

### 13.2. CD: `cd-deploy-eks.yml`

```mermaid
flowchart LR
  A[push main<br/>hoặc bấm tay] --> B[Đăng nhập AWS<br/>bằng OIDC] --> C[Build + push image<br/>tag = commit SHA] --> D[helm upgrade<br/>--reset-then-reuse-values<br/>--atomic] --> E[rollout status<br/>+ gọi thử qua ALB]
```

- Chỉ chạy khi bấm tay, hoặc push lên `main` **và** biến `DEPLOY_ENABLED = true`. Cụm EKS chỉ bật khi demo, nên mặc định không chạy.
- Đăng nhập AWS bằng OIDC (secret `AWS_ROLE_ARN` là ARN role, không phải key).
- Tag image bằng **commit SHA**: biết chính xác bản nào đang chạy, rollback về SHA cũ được.
- `--reset-then-reuse-values`: giữ các giá trị lần cài đầu (địa chỉ RDS, URL ECR, CIDR của ALB), chỉ đổi tag image. Pipeline không cần biết địa chỉ RDS.
- `--atomic`: nâng cấp lỗi (kể cả Job migrate lỗi, hoặc pod mới không sẵn sàng trong 10 phút) thì **tự rollback** về bản trước.

---

## 14. Quy trình triển khai lên EKS từ đầu đến cuối

```mermaid
flowchart TD
  A["1. terraform -chdir=infra/bootstrap apply<br/>(một lần: tạo bucket S3)"] --> B["2. Điền infra/backend.hcl, infra/terraform.tfvars<br/>(không commit)"]
  B --> C["3. preflight.sh --stage apply"] --> D["4. terraform -chdir=infra apply<br/>15-20 phút"]
  D --> E["5. deploy-eks.sh"] --> F["6. Demo qua địa chỉ ALB"] --> G["7. teardown-eks.sh<br/>10-15 phút"]
```

`deploy-eks.sh` làm 8 bước:

1. **Preflight**, kiểm công cụ (`aws`, `terraform`, `kubectl`, `helm`, `docker`...).
2. **Đọc output Terraform**: địa chỉ RDS, URL ECR, tên cụm, ARN role của controller, CIDR public subnet.
3. **Kết nối kubectl**: `aws eks update-kubeconfig`.
4. **Build và push image** (`linux/amd64`) lên ECR, tag theo commit.
5. **Cài add-on**: AWS Load Balancer Controller, Cluster Autoscaler, External Secrets Operator (ba cái gắn IAM role IRSA) và metrics-server.
6. **Chuẩn bị namespace**:
   - tạo namespace `devops-app`, gắn nhãn readiness gate;
   - tạo `SecretStore` (đọc Secrets Manager) và `ExternalSecret`, chờ operator tạo xong Secret `app-secrets`;
   - tải CA bundle của RDS và tạo ConfigMap `rds-ca`.
7. **`helm upgrade --install`** với `values-eks.yaml` và các `--set` lấy từ Terraform, kèm `--atomic --timeout 10m`.
8. **Chờ ALB** (thường 2-3 phút), in địa chỉ, rồi chạy **smoke test** qua ALB.

**Địa chỉ demo:** `http://k8s-devopsap-<chuỗi ngẫu nhiên>.us-east-1.elb.amazonaws.com`. Xem lại bằng `kubectl -n devops-app get ingress devops-app-ingress`. Địa chỉ đổi mỗi lần dựng lại cụm. Mới có địa chỉ mà gặp lỗi 503 thì chờ thêm 1-2 phút để ALB kiểm xong các pod.

---

## 15. Bảo mật: tổng hợp theo từng lớp

| Lớp | Biện pháp | Ở đâu |
|---|---|---|
| Mạng AWS | Node và RDS ở private subnet; RDS chỉ nhận 5432 từ app subnet; không có IP public | `infra/modules/network`, `database.tf` |
| Mạng trong cụm | NetworkPolicy: chỉ ALB và frontend gọi được backend | `networkpolicy.yaml` |
| Dữ liệu | RDS mã hoá lúc lưu; kết nối TLS `verify-full` | `database.tf`, `values-eks.yaml` |
| Danh tính | Không có AWS access key: IRSA cho ALB Controller, Cluster Autoscaler, External Secrets; OIDC cho GitHub; quyền tối thiểu | `iam_*.tf`, `secrets_manager.tf` |
| Bí mật | Không nằm trong git hay chart. Trên EKS: lưu ở **AWS Secrets Manager** (KMS, CloudTrail), External Secrets Operator đồng bộ vào cụm; Secret trong etcd mã hoá bằng KMS. `.env*` bị `.gitignore` chặn; gitleaks trong CI | `secrets_manager.tf`, `deploy-eks.sh`, CI |
| Container | Không chạy root; root filesystem chỉ đọc; bỏ mọi capability; không có token Kubernetes | `_helpers.tpl`, Dockerfile |
| Image | Trivy trong CI; ECR `scan_on_push`; vá gói hệ thống khi build | CI, `ecr.tf` |
| Ứng dụng | Mật khẩu băm scrypt; JWT thu hồi được; quiz token có chữ ký; làm sạch Markdown (XSS); CSP và các header bảo mật; lỗi không lộ chi tiết | backend, frontend |
| Cấu hình | `values.schema.json` chặn deploy với giá trị chưa điền | Helm chart |

---

## 16. Chi phí

| Thành phần | USD/giờ |
|---|---|
| EKS control plane | 0,10 |
| 2 × t3.small | ~0,042 |
| NAT Gateway | ~0,045 |
| ALB | ~0,025 |
| RDS db.t3.micro | ~0,018 |
| Public IPv4, EBS | ~0,015 |
| **Tổng** | **~0,24** |
| Node thứ 3 khi Cluster Autoscaler thêm | +0,021 |
| Secrets Manager (1 secret) | 0,40 USD/tháng, tính theo giờ tồn tại |

Một buổi 4 giờ khoảng 1 USD; quên tắt cả tháng khoảng 175 USD. Các cách nhóm giữ chi phí thấp: dựng khi cần và teardown bằng script, 1 NAT Gateway thay vì 2, RDS Single-AZ, node `t3.small`, ECR chỉ giữ 10 image, chọn Kubernetes còn hỗ trợ chuẩn, cảnh báo AWS Budgets.

---

## 17. Kết quả đã kiểm chứng trên EKS

Chạy thật trên EKS ngày 13/12/2026, sau đó đã teardown:

| Kiểm tra | Kết quả |
|---|---|
| Smoke test qua ALB | 19/19 đạt |
| NetworkPolicy | 6/6 đạt |
| Load test (k6) | 28.327 request, **0 lỗi**; HPA backend tăng từ 2 lên 4 pod, CPU đỉnh 175% so với request |
| Xoá pod đang chạy | Kubernetes tự tạo lại |
| Nâng cấp giống CD (`helm upgrade --reset-then-reuse-values`) | Thành công |
| Deploy image hỏng | `--atomic` tự rollback về bản trước |
| Drain node đang có tải | 1/83 request lỗi |
| Test giao diện | 26/26 đạt |

CI trên `main` (lần chạy sau khi sắp xếp lại thư mục) đạt 11/11 job, gồm cả e2e trên kind.

---

## 18. Giới hạn hiện tại

Nên nói thẳng khi thuyết trình, kèm hướng cải tiến:

| Giới hạn | Lý do | Hướng cải tiến |
|---|---|---|
| Chỉ có HTTP trên EKS | Không có tên miền | Mua tên miền, cấp chứng chỉ ACM, chạy `deploy-eks.sh --host ... --certificate-arn ...` (chart đã hỗ trợ) |
| RDS Single-AZ, 1 NAT Gateway | Tiết kiệm chi phí | Bật `db_multi_az`, thêm NAT ở AZ thứ hai |
| Cluster Autoscaler tối đa 3 node, một loại máy | Giữ chi phí thấp | Tăng `max_size`, hoặc chuyển sang Karpenter để chọn loại máy linh hoạt |
| Grafana chỉ chạy trên kind | `t3.small` không đủ RAM | Dùng `t3.medium`, hoặc Amazon Managed Prometheus/Grafana |
| CD chưa chạy thật từ GitHub | Cụm chỉ bật khi demo | Đã thử tương đương bằng tay (`helm upgrade` như CD); bật `DEPLOY_ENABLED` khi cụm đang chạy |
| JWT lưu ở `localStorage` | Đơn giản cho đồ án | Chuyển sang cookie `HttpOnly` |

---

## 19. Gợi ý dàn slide

1. **Giới thiệu:** bài toán, sản phẩm, thành viên.
2. **Demo chức năng:** Guest học và làm quiz; Admin quản lý nội dung.
3. **Kiến trúc tổng thể:** sơ đồ mục 3.1.
4. **Ứng dụng:** 3 tầng, các lớp backend, thiết kế quiz không trạng thái (mục 5.4).
5. **Đóng gói:** Dockerfile nhiều giai đoạn, không chạy root, 1 image dùng cho 3 việc.
6. **Hạ tầng dạng code:** Terraform, sơ đồ mạng (mục 11.2), state trên S3.
7. **Kubernetes và Helm:** tài nguyên chart tạo, thứ tự hook (mục 8.2).
8. **Sẵn sàng cao:** probe, rolling update, preStop, PDB, trải pod theo AZ, HPA.
9. **Bảo mật:** bảng mục 15.
10. **CI/CD:** 11 job CI, luồng CD với OIDC và `--atomic`.
11. **Môi trường test:** Compose, kind, EKS (mục 3.3); vì sao cần cụm kind.
12. **Giám sát:** metrics, dashboard, cảnh báo.
13. **Kết quả kiểm chứng:** bảng mục 17 (load test, HPA, rollback).
14. **Chi phí và vận hành:** bảng mục 16, deploy và teardown bằng script.
15. **Giới hạn và hướng phát triển:** mục 18.
16. **Demo trực tiếp và hỏi đáp.**

---

## 20. Câu hỏi hay gặp khi bảo vệ

**Vì sao dùng Helm mà không viết YAML thường?**
Cùng một bộ template dùng cho kind và EKS, chỉ khác file values. Helm có thứ tự cài (hook) để migrate chạy trước, lưu lịch sử phiên bản để rollback, và `--atomic` để tự rollback khi lỗi.

**Vì sao cần cụm kind khi đã có EKS?**
Để CI test chart trên Kubernetes thật ở mỗi pull request mà không tốn tiền và không phải bật EKS (mất khoảng 20 phút). Docker Desktop không thực thi NetworkPolicy nên không thay được kind.

**Nhiều pod backend thì quiz có bị lỗi khi lấy đề ở pod này, nộp ở pod khác không?**
Không. Backend không lưu phiên: mọi thông tin chấm điểm nằm trong `quiz_token` có chữ ký, pod nào có cùng `SECRET_KEY` cũng kiểm được.

**Người học có xem được đáp án trong token không?**
Token đọc được nhưng không chứa đáp án đúng, chỉ chứa id câu và thứ tự đã xáo. Đáp án đúng chỉ nằm trong database. Sửa token thì chữ ký sai.

**Làm sao đăng xuất được với JWT?**
Mỗi token mang `token_version`. Đăng xuất tăng số này trong database, mọi token cũ không còn khớp nên bị từ chối.

**Vì sao có hai endpoint health?**
Readiness (`/api/health`) kiểm database: lỗi thì ngừng gửi traffic tới pod. Liveness (`/api/live`) chỉ kiểm process: lỗi thì restart. Nếu liveness kiểm database, database chập chờn sẽ khiến toàn bộ backend bị restart vô ích.

**Cập nhật phiên bản có làm người dùng bị lỗi không?**
Rolling update với `maxUnavailable: 0`, pod mới phải sẵn sàng (cả với ALB) mới xoá pod cũ, pod cũ còn ngủ 15 giây trước khi tắt để phục vụ nốt request. Lúc drain node khi có tải, chỉ 1/83 request lỗi.

**Mật khẩu database và khoá bí mật để ở đâu?**
Không có trong git. Trên EKS chúng nằm trong **AWS Secrets Manager** (Terraform tạo, khoá sinh ngẫu nhiên). External Secrets Operator đọc bằng IAM role chỉ được đọc đúng secret đó, rồi tạo Secret Kubernetes `app-secrets` cho pod; Secret trong etcd được mã hoá bằng KMS. Pod ứng dụng không có quyền AWS nào. CI còn có gitleaks để bắt nếu lỡ commit.

**GitHub Actions lấy quyền AWS thế nào?**
Bằng OIDC: GitHub cấp token cho workflow, AWS đổi token đó lấy quyền tạm thời. Trust policy chỉ chấp nhận repo này, nhánh `main`. Không có access key nào lưu trên GitHub.

**Ai tạo ALB? Sao Terraform không tạo?**
AWS Load Balancer Controller tạo ALB khi đọc Ingress. Vì thế khi xoá phải xoá Ingress và chờ ALB biến mất trước, rồi mới `terraform destroy`.

**HPA tăng pod nhưng node đầy thì sao?**
Pod mới nằm `Pending`, Cluster Autoscaler thấy thì tăng Auto Scaling Group thêm một node (tối đa 3), khoảng 2-4 phút sau node Ready và pod được xếp vào. Hết tải khoảng 10 phút thì node thừa bị rút. Lần load test 13/12 (trước khi có autoscaler) HPA lên 4 pod backend vẫn vừa 2 node; muốn thấy chắc thêm node thì tạo pod giữ chỗ xin nhiều CPU (lệnh ở README).

**Migration có làm hỏng dữ liệu khi deploy bản mới không?**
Migrate chạy như Helm hook trước khi tạo pod mới, có khoá để không chạy chồng. Migration lỗi thì `--atomic` dừng nâng cấp và rollback, các pod cũ vẫn chạy.

**Vì sao chọn us-east-1 và Kubernetes 1.35?**
us-east-1 rẻ và có đủ dịch vụ. 1.35 còn hỗ trợ chuẩn tới 27/03/2027; bản đã hết hỗ trợ chuẩn bị tính phí control plane gấp 6 lần.
