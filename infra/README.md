# Hạ tầng Terraform (infra/)

Thư mục này tạo toàn bộ hạ tầng AWS của dự án bằng Terraform (region `us-east-1`, cluster `nt548-group6`). Tổng quan dự án, kiến trúc và chi phí: xem [README gốc](../README.md).

---

## 🏗️ Hạ tầng

VPC trải 2 AZ. Để tiết kiệm chi phí: RDS mặc định Single-AZ (bật Multi-AZ bằng biến `db_multi_az`) và chỉ có 1 NAT Gateway.

* **VPC**: Cấu hình DNS hostnames và DNS support.
* **Public Subnets**: Đặt Internet Gateway, Application Load Balancer (ALB) và NAT Gateway.
* **Private App Subnets**: Dành riêng cho EKS Worker Nodes (chạy Frontend/Backend Pods), kết nối Internet qua NAT Gateway.
* **Private Database Subnets**: Dành riêng cho RDS PostgreSQL, cách ly hoàn toàn khỏi Internet.
* **EKS**: Cluster `nt548-group6` (Kubernetes 1.35) với Managed Node Group `standard-workers` (t3.small, 2–3 node, Cluster Autoscaler tự thêm/bớt node trong khoảng này) đặt trong Private App Subnets, bật IRSA cho AWS Load Balancer Controller, Cluster Autoscaler và External Secrets Operator.
* **RDS PostgreSQL**: mã hoá ổ đĩa, backup tự động 1 ngày; DB Subnet Group phủ qua 2 Availability Zones (`us-east-1a`, `us-east-1b`), Security Group giới hạn kết nối qua port 5432 nội bộ từ App Subnets.
* **ECR**: 2 kho image (backend, frontend). **IAM**: role IRSA cho ALB Controller, Cluster Autoscaler, External Secrets Operator và role cho GitHub Actions (OIDC, không lưu access key).
* **Secrets Manager**: secret `nt548-group6/app` chứa bí mật của ứng dụng (mật khẩu DB, khoá JWT, tài khoản admin; khoá sinh ngẫu nhiên). External Secrets Operator đồng bộ nó vào Secret `app-secrets` trong cụm.
* **State**: lưu trên S3 (bucket do `bootstrap/` tạo), khoá bằng file `.tflock` trong S3.

---

## 📁 Cấu trúc thư mục `infra/`

```text
infra/
├── .gitkeep
├── provider.tf              # Khai báo nhà cung cấp AWS
├── backend.tf               # Lưu state trên S3 (bucket và region truyền qua backend.hcl khi init)
├── backend.hcl.example      # File mẫu, copy thành backend.hcl (không commit) rồi điền tên bucket
├── variables.tf             # Khai báo các biến đầu vào (Region, VPC CIDR, DB Credentials)
├── terraform.example.tfvars # File mẫu, copy thành terraform.tfvars (không commit) để điền giá trị thật
├── main.tf                  # Gọi module network (VPC Multi-AZ, Subnets, IGW, NAT Gateway, Route Tables)
├── modules/network/         # Module mạng: main.tf, variables.tf, output.tf
├── ecr.tf                   # 2 kho ECR (backend, frontend) + lifecycle giữ 10 image mới nhất
├── budget.tf                # AWS Budgets gửi email cảnh báo chi phí
├── eks.tf                   # EKS Cluster + Managed Node Group (module terraform-aws-modules/eks/aws)
├── iam_alb_controller.tf    # Role IRSA cho AWS Load Balancer Controller (tạo ALB từ Ingress)
├── iam_github_oidc.tf       # OIDC provider và role cho workflow CD trên GitHub Actions
├── iam_cluster_autoscaler.tf # Role IRSA cho Cluster Autoscaler (thêm/bớt node của node group)
├── secrets_manager.tf       # Secret của ứng dụng trong Secrets Manager + role IRSA cho External Secrets Operator
├── database.tf              # Cấu hình RDS Subnet Group, Security Group & PostgreSQL Instance
├── outputs.tf               # VPC ID, RDS endpoint, EKS endpoint/OIDC, URL ECR và lệnh cập nhật kubeconfig
└── bootstrap/               # Stack riêng tạo S3 bucket chứa state (chạy một lần, state local)
```

---

## 🚀 Triển khai

Cách triển khai và gỡ: xem [README gốc](../README.md#3-triển-khai-lên-aws-eks), mục *Triển khai lên AWS EKS*.

---

## 🧹 Dọn dẹp sau khi demo

EKS, NAT Gateway và ALB tính tiền theo giờ, nhớ xoá ngay sau khi demo:

```bash
bash scripts/teardown-eks.sh
```

Script xoá ứng dụng, **chờ ALB biến mất**, gỡ ALB Controller rồi mới `terraform destroy`. Thứ tự này quan trọng: ALB do controller tạo, không nằm trong state Terraform, nên xoá hạ tầng trước sẽ để ALB mồ côi, vẫn tính tiền và chặn việc xoá VPC (xem phần đầu `scripts/teardown-eks.sh`). Bucket state của `bootstrap/` được giữ lại.

Kiểm tra trên AWS Console (region `us-east-1`) không còn: **NAT Gateway**, **Elastic IP**, **Load Balancer**.

---

## ⚙️ Biến đầu vào

| Biến | Ý nghĩa | Mặc định | Bắt buộc |
|---|---|---|---|
| `aws_region` | Region deploy | `us-east-1` | Không |
| `project_name` | Tiền tố tên tài nguyên | `nt548-group6` | Không |
| `environment` | Môi trường (dev, prod) | `dev` | Không |
| `vpc_cidr` | CIDR của VPC | `10.0.0.0/16` | Không |
| `db_username` | Tài khoản admin RDS | `postgres` | Không |
| `db_password` | Mật khẩu admin RDS (sensitive) | — | **Có** |
| `db_multi_az` | Bật RDS Multi-AZ | `false` | Không |
| `alert_email` | Email nhận cảnh báo AWS Budgets | — | **Có** |
| `monthly_budget_usd` | Ngân sách hàng tháng (USD) | `20` | Không |
| `node_instance_type` | Loại EC2 của node EKS (khai báo trong `eks.tf`) | `t3.small` | Không |
| `cluster_endpoint_public_access_cidrs` | Dải IP được gọi API của EKS (khai báo trong `eks.tf`) | `["0.0.0.0/0"]` | Không |
| `github_repo` | Repo GitHub được phép dùng role CD (khai báo trong `iam_github_oidc.tf`) | `MichaelSkyman/NT548-Group-6` | Không |
| `github_branch` | Nhánh được phép dùng role CD (khai báo trong `iam_github_oidc.tf`) | `main` | Không |
