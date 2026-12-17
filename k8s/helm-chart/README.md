# Helm chart `devops-app`

Chart trong thư mục này (`k8s/helm-chart/`) triển khai frontend, backend, ConfigMap, Service và Ingress. Job migrate chạy trước khi cài/nâng cấp; Job seed chạy sau khi cài/nâng cấp. HPA, PDB và NetworkPolicy được định nghĩa trong `templates/`. Tên chart và tên release là `devops-app`.

| File / thư mục | Môi trường | Ghi chú |
|---|---|---|
| `values.yaml` | Mặc định | Các giá trị chung; đọc trước khi ghi đè. `values.schema.json` kiểm kiểu và chặn placeholder |
| `values-local.yaml` | Kubernetes của Docker Desktop | PostgreSQL trong cluster, Ingress class `traefik`, image local |
| `values-kind.yaml` | Cụm kind (`k8s/local-cluster/kind/`) | Như local, thêm toleration để tạo lại pod khi node mất liên lạc và NetworkPolicy cho Traefik; dùng ở máy và trong CI |
| `values-eks.yaml` | AWS EKS | RDS, TLS `verify-full`, ALB và image ECR; các placeholder được `scripts/deploy-eks.sh` thay thế |
| `ci-test-values/eks-values.yaml` | Chỉ CI | Giá trị giả để lint/render `values-eks.yaml` khi không có AWS; không dùng khi deploy |
| `tests/` | Chỉ CI | Test helm-unittest (thứ tự hook, probe, bảo mật pod, Ingress, NetworkPolicy) |

`ci-test-values/` và `tests/` nằm trong `.helmignore`, không được đóng vào gói chart.

## Kiểm tra chart

Chạy từ thư mục gốc của repo:

```bash
helm lint k8s/helm-chart -f k8s/helm-chart/values-local.yaml
helm lint k8s/helm-chart -f k8s/helm-chart/values-kind.yaml
helm lint k8s/helm-chart -f k8s/helm-chart/values-eks.yaml -f k8s/helm-chart/ci-test-values/eks-values.yaml
helm template ci k8s/helm-chart -n devops-app -f k8s/helm-chart/values-local.yaml > /tmp/devops-app-local.yaml

# helm-unittest (cần Docker)
docker run --rm -v "$PWD/k8s:/apps" helmunittest/helm-unittest:3.20.2-1.1.0 helm-chart
```

CI còn kiểm YAML render bằng kubeconform theo Kubernetes 1.35.

## Triển khai

Xem [Kubernetes ở máy](../../README.md#2-chạy-trên-kubernetes-ở-máy-kind-docker-desktop) hoặc [AWS EKS](../../README.md#3-triển-khai-lên-aws-eks). AWS dùng `scripts/deploy-eks.sh` để lấy output Terraform, tạo Secret/CA và truyền endpoint RDS, image ECR vào chart. Workflow CD (`.github/workflows/cd-deploy-eks.yml`) chỉ nâng cấp release đã cài.
