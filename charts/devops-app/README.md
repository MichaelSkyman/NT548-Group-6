# Helm chart `devops-app`

Chart trong thư mục này triển khai frontend, backend, ConfigMap, Service và Ingress. Job migrate chạy trước khi cài/nâng cấp; Job seed chạy sau khi cài/nâng cấp. HPA, PDB và NetworkPolicy được định nghĩa trong `templates/`.

| Values file | Môi trường | Ghi chú |
|---|---|---|
| `values.yaml` | Mặc định | Các giá trị chung; đọc trước khi ghi đè |
| `values-local.yaml` | Kubernetes của Docker Desktop | PostgreSQL trong cluster, Ingress class `traefik`, image local |
| `values-eks.yaml` | AWS EKS | RDS, TLS `verify-full`, ALB và image ECR; các placeholder được script deploy thay thế |

## Kiểm tra chart

```bash
helm lint charts/devops-app -f charts/devops-app/values-local.yaml
helm lint charts/devops-app -f charts/devops-app/values-eks.yaml
helm template ci charts/devops-app -n devops-app -f charts/devops-app/values-local.yaml > /tmp/devops-app-local.yaml
```

Các lệnh chạy từ repo root. CI còn kiểm YAML render bằng kubeconform theo Kubernetes 1.35.

## Triển khai

Xem [Kubernetes local](../../README.md#2-chạy-trên-kubernetes-local-docker-desktop-bằng-helm) hoặc [AWS EKS](../../README.md#3-triển-khai-lên-aws-eks). AWS dùng `scripts/deploy-eks.sh` để lấy output Terraform, tạo Secret/CA và truyền endpoint RDS, image ECR vào chart. Không deploy trực tiếp `k8s/legacy/`; đó là manifest lưu để tham khảo.
