# NT548 - Nhóm 6: DevOps Learning Platform trên AWS EKS

Ứng dụng web 3 tầng (**React + Flask + PostgreSQL**) học DevOps theo mô hình *Guest học tự do / Admin quản trị nội dung*, được đóng gói bằng Docker, triển khai lên **AWS EKS** bằng **Terraform** (hạ tầng) và **Helm** (ứng dụng), có CI/CD bằng **GitHub Actions**.

> **Trạng thái kiểm chứng (2026-12-17).** Ở máy: Docker Compose, cụm kind và Kubernetes của Docker Desktop (Helm chart, HPA, probe, hook migrate/seed, NetworkPolicy, HTTPS tự ký, Prometheus/Grafana), toàn bộ test. **Trên AWS: đã deploy thật lên EKS ngày 13/12/2026** bằng `deploy-eks.sh`: smoke test 19/19, NetworkPolicy 6/6, load test 28.327 request 0 lỗi (HPA backend tăng 2 lên 4 pod), image lỗi tự rollback; sau đó đã teardown. Chưa chạy thật: workflow CD trên GitHub (cần dựng lại hạ tầng và thêm secret `AWS_ROLE_ARN`). EKS chỉ chạy HTTP vì nhóm không có tên miền. Cluster Autoscaler và AWS Secrets Manager (External Secrets Operator) được thêm ngày 17/12, **chưa chạy thật trên EKS** (mới kiểm `terraform validate`, render chart, shellcheck).

## Kiến trúc

```
                      Internet
                         │
                ┌────────▼────────┐        Public subnet (2 AZ)
                │  ALB (Ingress)  │        + NAT Gateway
                └───┬─────────┬───┘
            /api/*  │         │  /*
        ┌───────────▼──┐   ┌──▼───────────┐     Private-app subnet (2 AZ)
        │ backend (x2) │   │ frontend (x2)│     EKS managed node group
        │ Flask :8000  │   │ nginx  :8080 │     (t3.small 2-3 node theo Cluster Autoscaler,
        └──────┬───────┘   └──────────────┘      HPA 2-4 pod; bí mật từ Secrets Manager)
               │ TLS (verify-full)
        ┌──────▼───────┐                        Private-db subnet (2 AZ)
        │ RDS Postgres │                        không ra Internet
        └──────────────┘
```

| Tầng | Công nghệ | Ghi chú |
|---|---|---|
| Frontend | React, Vite, Tailwind, nginx | Image chạy user không phải root (uid 101) |
| Backend | Flask, SQLAlchemy, Alembic, gunicorn | `/api/health` (readiness), `/api/live` (liveness) |
| Database | PostgreSQL 15 | Local: container. AWS: RDS trong subnet riêng |
| Hạ tầng | Terraform | VPC 2 AZ, EKS 1.35, RDS, ECR, Secrets Manager, IAM (IRSA, GitHub OIDC), state trên S3 |
| Triển khai | Helm chart `k8s/helm-chart` | Hook migrate (trước) và seed (sau), HPA, PDB, NetworkPolicy |
| CI/CD | GitHub Actions | CI: test, lint, build, validate. CD: build, push ECR, `helm upgrade` |

## Cấu trúc repo

```
backend/                        Flask API, migrations (Alembic), CLI database, test
frontend/                       React + Vite, Dockerfile, nginx.conf (xem frontend/README.md)
compose.yaml                    Chạy cả 3 tầng ở local bằng Docker Compose
docker-compose/                 nginx.conf: proxy giả lập ALB cho Compose (/api -> backend, còn lại -> frontend)
k8s/                            Mọi thứ chạy trên Kubernetes
  helm-chart/                   Helm chart của app, dùng cho cả local, kind và EKS (values-local, values-kind, values-eks)
    ci-test-values/             Giá trị giả chỉ để CI lint/render chart EKS, không dùng khi deploy
  local-cluster/                Cluster kind ở máy và trong CI, để test và smoke test (scripts/local-up.sh)
    kind/                       Cluster 3 node, Traefik (vai ALB), metrics-server, cert-manager
    https-local-ca/             CA tự ký cho HTTPS ở local (local-up.sh --tls)
    postgres/                   PostgreSQL chạy trong cluster local (thay cho RDS)
  monitoring/                   Prometheus, Grafana, dashboard, cảnh báo (scripts/setup-monitoring.sh)
infra/                          Terraform: VPC, EKS, RDS, ECR, IAM...  (infra/bootstrap = bucket S3 chứa state)
scripts/                        deploy-eks.sh, teardown-eks.sh, local-up.sh, smoke-test.sh, loadtest.sh...
.github/workflows/              ci-test-build-scan.yml (CI: test, build, quét bảo mật, e2e trên kind)
                                cd-deploy-eks.yml (CD: build, push ECR, helm upgrade lên EKS)
docs/                           Mục lục tài liệu, báo cáo tích hợp các nhánh
```

## 1. Chạy local bằng Docker Compose (nhanh nhất)

Cần: Docker.

```bash
cp .env.example .env     # điền DB_PASSWORD, SECRET_KEY, JWT_SECRET_KEY, ADMIN_PASSWORD (>= 12 ký tự)
docker compose up -d --build
```

Mở **http://localhost:8080**. Thứ tự khởi động: `postgres` → `migrate` → `seed` → `backend` → `proxy`. Đăng nhập admin bằng `ADMIN_USERNAME` / `ADMIN_PASSWORD` trong `.env`.

```bash
docker compose down        # dừng, giữ dữ liệu
docker compose down -v     # dừng và xoá cả dữ liệu
```

## 2. Chạy trên Kubernetes ở máy (kind, Docker Desktop)

Dùng để thử Helm chart, HPA, NetworkPolicy và chạy smoke test mà không tốn tiền AWS. CI trên GitHub (job **Kubernetes e2e**) cũng dựng đúng cụm này. Cấu hình cụm nằm ở `k8s/local-cluster/`.

Cần: Docker, `kubectl`, `helm` (3.14+), `curl`, `python3`; target mặc định cần thêm `kind` (trong PATH, ở `.tmp/bin/` hoặc biến `KIND`). Cụm kind tốn nhiều RAM: dừng Docker Compose (`docker compose stop`) trước khi bật.

```bash
bash scripts/local-up.sh                           # cụm kind 3 node -> http://localhost:8088
bash scripts/local-up.sh --tls                     # thêm HTTPS (CA tự ký) -> https://devops.localhost:8443
bash scripts/local-up.sh --target docker-desktop   # Kubernetes của Docker Desktop -> http://localhost

bash scripts/smoke-test.sh http://localhost:8088   # kiểm nhanh toàn hệ thống
bash scripts/netpol-test.sh                        # kiểm NetworkPolicy (mặc định context kind-nt548)

bash scripts/local-down.sh                         # gỡ cụm kind, mất dữ liệu trong cụm
```

Script tự build image, cài Traefik (đóng vai ALB), metrics-server (cho HPA), PostgreSQL trong cụm (thay RDS), rồi cài chart với `values-kind.yaml` (kind) hoặc `values-local.yaml` (Docker Desktop). Secret của ứng dụng lấy từ `.env.k8s.local`; chưa có thì script tự sinh giá trị ngẫu nhiên. Kiểm tra: `kubectl -n devops-app get pods,hpa,ingress`.

> **Vì sao dùng Traefik mà không dùng ingress-nginx?** Ingress NGINX đã ngừng bảo trì từ 03/2026 (không còn bản vá bảo mật).

### Giám sát (Prometheus, Grafana)

Cài sau khi ứng dụng đã chạy trên cụm. ServiceMonitor, cảnh báo và dashboard nằm ở `k8s/monitoring/`.

```bash
bash scripts/setup-monitoring.sh --context kind-nt548
kubectl --context kind-nt548 -n monitoring port-forward service/monitoring-grafana 3000:80
```

Mở http://localhost:3000, dashboard **DevOps App**, tài khoản `admin`; mật khẩu sinh ngẫu nhiên, lấy bằng lệnh script in ra ở cuối. Grafana không có Ingress, chỉ vào được qua `port-forward`. Script cũng chạy được trên EKS (đổi `--context`), nhưng nhóm chỉ dùng ở máy để đỡ tài nguyên của 2 node `t3.small`. Gỡ: thêm `--uninstall`.

<details>
<summary>Làm tay từng bước trên Kubernetes của Docker Desktop (không dùng script)</summary>

Bật **Settings → Kubernetes** trong Docker Desktop, rồi:

```bash
# Ingress controller (Traefik) và metrics-server (cho HPA)
helm repo add traefik https://traefik.github.io/charts
helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server/
helm upgrade --install traefik traefik/traefik --version 42.4.1 -n traefik --create-namespace --wait
helm upgrade --install metrics-server metrics-server/metrics-server --version 3.14.0 \
  -n kube-system --set 'args={--kubelet-insecure-tls}' --wait

# Image local (cùng tên với compose: nt548-backend:dev, nt548-frontend:dev)
docker compose build backend frontend

# Secret: tạo file .env.k8s.local (bị .gitignore chặn) gồm các dòng
#   DB_USER=devops_app  DB_PASSWORD=...  SECRET_KEY=...  JWT_SECRET_KEY=...
#   ADMIN_USERNAME=admin  ADMIN_PASSWORD=...        (mỗi biến một dòng)
kubectl create namespace devops-app
kubectl -n devops-app create secret generic app-secrets --from-env-file=.env.k8s.local

# Database local (thay cho RDS) rồi ứng dụng
kubectl apply -f k8s/local-cluster/postgres/postgres.yaml
helm upgrade --install devops-app k8s/helm-chart -n devops-app \
  -f k8s/helm-chart/values-local.yaml --wait --timeout 5m
```

Mở **http://localhost**. Gỡ: `helm uninstall devops-app -n devops-app && kubectl delete ns devops-app`.

</details>

## 3. Triển khai lên AWS EKS

**Chi phí: khoảng 0,24 USD/giờ khi bật** (xem mục Chi phí). Chỉ bật khi cần, và **luôn chạy teardown sau buổi làm việc**.

Cần (máy Linux): AWS CLI đã đăng nhập, `terraform >= 1.10`, `helm >= 3.14`, `kubectl`, `docker`, `python3`, `git`.

```bash
# 1. State trên S3 (làm một lần)
terraform -chdir=infra/bootstrap init
terraform -chdir=infra/bootstrap apply
terraform -chdir=infra/bootstrap output -raw state_bucket      # tên bucket

# 2. Cấu hình (các file này bị .gitignore chặn, không commit)
cp infra/terraform.example.tfvars infra/terraform.tfvars        # điền db_password, alert_email
cp infra/backend.hcl.example infra/backend.hcl                  # điền tên bucket ở bước 1

# 3. Hạ tầng: VPC, EKS, RDS, ECR, Secrets Manager, IAM (mất 15-20 phút)
terraform -chdir=infra init -backend-config=backend.hcl
terraform -chdir=infra plan
terraform -chdir=infra apply

# 4. Ứng dụng: build + push image, cài ALB Controller, metrics-server, Cluster Autoscaler,
#    External Secrets Operator; đồng bộ Secret từ Secrets Manager; cài chart; in địa chỉ ALB
bash scripts/deploy-eks.sh
```

**Bí mật** (mật khẩu DB, `SECRET_KEY`, `JWT_SECRET_KEY`, tài khoản admin) nằm trong AWS Secrets Manager, secret `nt548-group6/app` do Terraform tạo (khoá sinh ngẫu nhiên, mật khẩu DB lấy từ `terraform.tfvars`). External Secrets Operator trong cụm đọc secret này bằng IRSA (chỉ được đọc đúng secret đó) rồi tạo Secret Kubernetes `app-secrets` cho chart, đồng bộ lại mỗi giờ. Không còn file bí mật trên máy người deploy. Lấy mật khẩu admin khi cần: `aws secretsmanager get-secret-value --secret-id nt548-group6/app --query SecretString --output text`. Đổi giá trị trong Secrets Manager xong thì `kubectl -n devops-app rollout restart deploy/backend` để pod nạp lại.

**Cluster Autoscaler** chạy trong `kube-system`, dùng IRSA để sửa Auto Scaling Group của node group: có pod `Pending` vì hết chỗ thì thêm node (tối đa 3), node vắng việc khoảng 10 phút thì rút (tối thiểu 2).

`deploy-eks.sh` chạy lại an toàn. Chỉ cập nhật image mà không cài lại add-on: `bash scripts/deploy-eks.sh --tag <tag>`; hoặc dùng workflow **CD** trên GitHub (xem mục CI/CD).

**Địa chỉ để mở ứng dụng (demo):** cuối `deploy-eks.sh` in địa chỉ ALB dạng `http://k8s-devopsap-<...>.us-east-1.elb.amazonaws.com` (ALB cần 2-3 phút để tạo; gặp 503 thì chờ thêm 1-2 phút). Xem lại bất cứ lúc nào: `kubectl -n devops-app get ingress devops-app-ingress` (cột `ADDRESS`). Địa chỉ **đổi sau mỗi lần dựng lại cụm**, nên lấy địa chỉ mới trong ngày demo. Trang quản trị ở `/admin/login`.

### Công cụ kiểm tra và đo

Tất cả đều là script bash trong `scripts/`, xem `--help` của từng script.

| Script | Dùng khi nào |
|---|---|
| `bash scripts/preflight.sh --stage apply` | Trước `terraform apply`: kiểm công cụ, đăng nhập AWS, `terraform.tfvars` và `backend.hcl` đã điền, bucket state truy cập được |
| `bash scripts/aws-audit.sh` | Trước khi bắt đầu và sau mỗi buổi: quét tài nguyên còn tính tiền (mặc định `us-east-1` và `ap-southeast-1`, đổi bằng biến `AUDIT_REGIONS`), ước lượng USD/giờ. Chỉ đọc, không xoá gì |
| `bash scripts/smoke-test.sh <url>` | Sau khi deploy: kiểm trang chủ, health, topic, quiz không lộ đáp án, phân quyền, đăng nhập admin (đặt `ADMIN_USERNAME` và `ADMIN_PASSWORD` nếu muốn). Dùng được với Compose (`http://localhost:8080`), cluster local (`http://localhost`) và ALB |
| `bash scripts/netpol-test.sh --context <ctx> --base-url <url>` | Kiểm NetworkPolicy bằng pod tạm: nguồn lạ bị chặn, đường đi hợp lệ vẫn thông |
| `bash scripts/loadtest.sh <url>` | Minh chứng HPA và Cluster Autoscaler: sinh tải bằng k6, lưu dòng thời gian HPA, số node Ready và số pod Pending vào `.tmp/loadtest/` (không commit). Node thêm ra tốn tiền, nên chạy ngắn |

`deploy-eks.sh` tự gọi `preflight.sh` ở đầu và `smoke-test.sh` ở cuối.

**Minh chứng Cluster Autoscaler chắc chắn hơn load test** (HPA tối đa 4 pod mỗi loại có thể vẫn vừa 2 node): tạo pod giữ chỗ xin nhiều CPU để cụm hết chỗ, xem node thứ 3 xuất hiện, rồi xoá.

```bash
kubectl create deployment ca-demo --image=registry.k8s.io/pause:3.10 --replicas=0
kubectl set resources deployment ca-demo --requests=cpu=500m,memory=256Mi
kubectl scale deployment ca-demo --replicas=4
kubectl get pods -l app=ca-demo -w                  # vài pod Pending
kubectl get nodes -w                                # 2-4 phút sau có node thứ 3 Ready
kubectl -n kube-system logs deploy/cluster-autoscaler | grep -i scale-up
kubectl delete deployment ca-demo                   # khoảng 10 phút sau node thừa bị rút
```

### Gỡ toàn bộ (bắt buộc sau mỗi buổi)

```bash
bash scripts/teardown-eks.sh
```

Script xoá Ingress, **chờ ALB biến mất**, gỡ ALB Controller (cùng metrics-server, Cluster Autoscaler, External Secrets Operator) rồi mới `terraform destroy`; secret trong Secrets Manager bị xoá ngay, không chờ 7-30 ngày. Thứ tự này quan trọng: ALB do controller tạo, không nằm trong state Terraform, nếu `destroy` trước thì ALB thành mồ côi, vẫn tính tiền và chặn việc xoá VPC. Cuối cùng script kiểm tra không còn NAT Gateway, Elastic IP, Load Balancer, EKS, RDS. Bucket state ở `infra/bootstrap` được giữ lại (chi phí gần như bằng 0).

## 4. CI/CD (GitHub Actions)

- **CI** (`ci-test-build-scan.yml`, mỗi Pull Request, push lên `main` hoặc bấm tay): pytest với PostgreSQL thật; lint và build frontend; build 2 image Docker; `terraform fmt/validate`; `helm lint`, helm-unittest và `kubeconform`; shellcheck; `docker compose config`; dựng cụm kind (`k8s/local-cluster/`) để chạy smoke test và kiểm NetworkPolicy; quét bí mật (gitleaks) và lỗ hổng image (Trivy).
- **CD** (`cd-deploy-eks.yml`, chạy tay hoặc khi bật biến `DEPLOY_ENABLED=true`): đăng nhập AWS bằng **OIDC** (không lưu access key), build và push image lên ECR theo commit SHA, `helm upgrade --atomic` (lỗi thì tự rollback). Chỉ **nâng cấp** release đã được cài bằng `deploy-eks.sh`.
- Cần GitHub Secret `AWS_ROLE_ARN` = output `github_actions_role_arn` của Terraform.

## Chi phí ước lượng (us-east-1)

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

Một buổi 4 giờ khoảng 1 USD; **bỏ quên cả tháng khoảng 175 USD**. Đơn giá là ước lượng, kiểm lại bằng AWS Pricing Calculator. Terraform tạo sẵn cảnh báo AWS Budgets qua email.

## Xử lý sự cố nhanh

| Hiện tượng | Nguyên nhân thường gặp | Cách xử lý |
|---|---|---|
| Pod `ImagePullBackOff` | Sai tên/tag image, hoặc image chưa push lên ECR | `kubectl -n devops-app describe pod <tên>`, xem mục Events |
| Pod kẹt `ContainerCreating` / `CreateContainerConfigError` | Thiếu ConfigMap `rds-ca`, hoặc Secret `app-secrets` chưa được đồng bộ từ Secrets Manager | `kubectl -n devops-app describe externalsecret app-secrets`; `kubectl -n external-secrets logs deploy/external-secrets`; chạy lại `deploy-eks.sh` |
| Pod `Pending` lâu, không thêm node | Cluster Autoscaler chưa chạy, thiếu quyền IAM, hoặc đã tới `max_size = 3` | `kubectl -n kube-system logs deploy/cluster-autoscaler` |
| `/api/*` trả 503, trang chủ vẫn lên | Backend mất kết nối DB (readiness rớt, pod không bị restart) | Kiểm tra RDS và security group; xem `kubectl -n devops-app logs deploy/backend` |
| Ingress không có địa chỉ | ALB Controller chưa chạy hoặc thiếu quyền IAM | `kubectl -n kube-system logs deploy/aws-load-balancer-controller` |
| `helm upgrade` treo lâu | Job migrate lỗi (image sai, DB chưa lên) | `kubectl -n devops-app logs job/db-migrate`; `--atomic` sẽ rollback sau timeout |
| Teardown báo ALB chưa mất | Controller chưa kịp xoá | Chờ thêm; xem log controller; **không** gỡ controller thủ công trước khi ALB mất |

## Phân công

> TODO: điền tên thành viên và phần phụ trách thật trước khi nộp.

| Thành viên | Phần phụ trách |
|---|---|
| `<Họ tên>` | Backend (Flask, database, migration) |
| `<Họ tên>` | Frontend (React) |
| `<Họ tên>` | Kubernetes và Helm |
| `<Họ tên>` | Hạ tầng Terraform (VPC, EKS, RDS, ECR) |
| `<Họ tên>` | CI/CD |

## Ảnh minh chứng

Ảnh minh chứng chưa nằm trong repo; sẽ được làm lại. Checklist dưới đây dùng để theo dõi khi demo.

- [ ] `terraform apply` thành công (danh sách tài nguyên)
- [ ] `kubectl get nodes,pods,hpa,ingress -n devops-app`
- [ ] Trang web mở qua địa chỉ ALB (trang chủ, quiz, trang admin)
- [x] HPA tự tăng số pod khi chạy tải (ngày 13/12: backend 2 lên 4 pod, 0 request lỗi; số liệu không còn trong repo)
- [ ] Pipeline CI xanh và CD thành công trên GitHub Actions
- [ ] Màn hình Billing/Budgets và kết quả `teardown-eks.sh` (không còn tài nguyên)

## Tài liệu liên quan

- [docs/README.md](docs/README.md): mục lục và trạng thái kiểm chứng
- [backend/README.md](backend/README.md): API, cấu hình và kiểm thử backend
- [backend/database/README.md](backend/database/README.md): database, migration, tài khoản admin
- [frontend/README.md](frontend/README.md): chi tiết frontend
- [k8s/helm-chart/README.md](k8s/helm-chart/README.md): Helm chart và values
- [infra/README.md](infra/README.md): hạ tầng Terraform
