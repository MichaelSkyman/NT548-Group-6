# Lệnh demo trên AWS EKS (cho ngày thuyết trình)

Các lệnh xếp theo thứ tự chạy, từ bật cụm, demo 5 yêu cầu, tới gỡ. Chạy trong **Git Bash** từ thư mục gốc repo.
Chi phí khi cụm bật khoảng **0,24 USD/giờ**. Xong buổi phải chạy mục 7 (teardown).

Mẹo: mở **ba cửa sổ** Git Bash ngay từ đầu. Cửa sổ 1 chạy lệnh; cửa sổ 2 để `-w` (theo dõi) pod, node, HPA cho khán giả xem; cửa sổ 3 gọi `curl` liên tục để chứng minh ứng dụng không gián đoạn.

**Ba quy tắc (rút ra từ buổi chạy thử 17/12):**
1. Mỗi cửa sổ mới phải chạy mục 0 **và** lệnh gán `ALB`, `CTX` ở mục 1. Biến không dùng chung giữa các cửa sổ: `curl` ra `000` gần như luôn là do `$ALB` rỗng (`echo $ALB` để kiểm).
2. **Không bấm Ctrl+C** khi `terraform` hay `helm` đang chạy. Ngắt `helm upgrade --atomic` giữa chừng làm release kẹt ở `pending-rollback` (cách gỡ ở mục Sự cố nhanh).
3. Không chiếu mật khẩu lên màn hình; các lệnh dưới đây chỉ in tên khoá.

---

## 0. Chuẩn bị (mỗi cửa sổ Git Bash mới)

```bash
cd /d/NT548-Group-6
# Máy Windows của nhóm: terraform, aws, helm cài ngoài PATH mặc định
export PATH="$PATH:/f/tools/nt548/terraform:/f/tools/nt548/aws/Amazon/AWSCLIV2:/c/Users/Admin/AppData/Local/Microsoft/WinGet/Packages/Helm.Helm_Microsoft.Winget.Source_8wekyb3d8bbwe/windows-amd64"
export AWS_REGION=us-east-1
aws sts get-caller-identity --query Account --output text   # đã đăng nhập AWS chưa
```

Docker Desktop phải đang chạy (script build image): `docker info` không báo lỗi.

---

## 1. Bật cụm (làm trước giờ demo 40 phút)

```bash
bash scripts/aws-audit.sh                       # tài khoản đang có gì tính tiền (chỉ đọc)
bash scripts/preflight.sh --stage apply         # công cụ, đăng nhập, tfvars, bucket state

terraform -chdir=infra init -backend-config=backend.hcl
terraform -chdir=infra plan -out=tfplan        # đọc kỹ: "81 to add, 0 to change, 0 to destroy"
terraform -chdir=infra apply tfplan             # chạy đúng bản plan đã duyệt; 15-20 phút (EKS khoảng 12 phút)

bash scripts/deploy-eks.sh                      # build/push image, cài add-on, đồng bộ secret, cài chart, smoke test; 8-10 phút
```

`deploy-eks.sh` in ra cuối cùng: địa chỉ ALB và kết quả smoke test (17/12: 19/19). Mã thoát 3 = đã cài nhưng smoke test lỗi.
Từ lúc `apply` tới khi ứng dụng sẵn sàng khoảng 30 phút, nên bắt đầu sớm 40 phút.

Lưu địa chỉ ALB vào biến để dùng cho các lệnh sau (mỗi cửa sổ chạy một lần):

```bash
ALB=$(kubectl -n devops-app get ingress devops-app-ingress -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
CTX=$(kubectl config current-context)
echo "http://$ALB"                              # mở bằng trình duyệt; trang admin ở /admin/login
```

Mật khẩu admin (chỉ xem khi cần, đừng chiếu lên màn hình):

```bash
aws secretsmanager get-secret-value --secret-id nt548-group6/app --query SecretString --output text
```

---

## 2. Yêu cầu 1: Hệ thống 3 tầng

```bash
kubectl get nodes -L topology.kubernetes.io/zone        # 2 node, 2 AZ
kubectl -n devops-app get deploy,pods,svc,ingress -o wide
kubectl -n devops-app get pods -o wide                  # pod trải trên 2 node
curl -s "http://$ALB/api/health"; echo                  # {"database":"connected",...}: backend nói chuyện được với RDS
terraform -chdir=infra output rds_address               # RDS là endpoint riêng, không chạy trong cụm
aws rds describe-db-instances --db-instance-identifier nt548-group6-postgres-db \
  --query 'DBInstances[0].[PubliclyAccessible,StorageEncrypted,DBSubnetGroup.DBSubnetGroupName]'
```

Nói: tầng web (frontend nginx) và tầng ứng dụng (backend Flask) chạy trên EKS ở private subnet; tầng dữ liệu là RDS ở subnet DB riêng, không có IP public, có mã hoá; vào từ Internet chỉ qua ALB.

---

## 3. Yêu cầu 2: Kết nối và bảo mật

```bash
# 19 kiểm tra, gồm đăng nhập admin; mật khẩu đọc từ Secret đã đồng bộ, không in ra màn hình
ADMIN_USERNAME=admin ADMIN_PASSWORD="$(kubectl -n devops-app get secret app-secrets -o jsonpath='{.data.ADMIN_PASSWORD}' | base64 -d)" \
  bash scripts/smoke-test.sh "http://$ALB"
bash scripts/netpol-test.sh --context "$CTX" --base-url "http://$ALB"   # pod lạ bị chặn, đường hợp lệ vẫn thông
```

Bí mật lấy từ AWS Secrets Manager:

```bash
aws secretsmanager describe-secret --secret-id nt548-group6/app --query '[Name,KmsKeyId,LastAccessedDate]'
kubectl -n devops-app get externalsecret app-secrets              # READY True, đồng bộ từ Secrets Manager
kubectl -n devops-app get secret app-secrets -o go-template='{{range $k,$v := .data}}{{$k}} {{end}}'; echo   # chỉ in tên khoá, không in giá trị
kubectl -n external-secrets get sa external-secrets -o jsonpath='{.metadata.annotations}'; echo   # IRSA: chỉ operator có role
kubectl -n devops-app get pod -l app=backend -o jsonpath='{.items[0].spec.automountServiceAccountToken}'; echo   # false: pod app không có token
```

Bảo mật pod (không root, filesystem chỉ đọc):

```bash
kubectl -n devops-app get pod -l app=backend -o jsonpath='{.items[0].spec.containers[0].securityContext}'; echo
```

---

## 4. Yêu cầu 3: Kiểm thử tải

Cửa sổ 2 (theo dõi):

```bash
kubectl -n devops-app get hpa -w
```

Cửa sổ 1:

```bash
bash scripts/loadtest.sh "http://$ALB" --vus 40 --duration 3m --context "$CTX"
```

Cuối lệnh in: số request, tỉ lệ lỗi, độ trễ p95, dòng thời gian HPA, số node và pod Pending. Báo cáo lưu ở `.tmp/loadtest/`.
Lần đo 17/12: 28.286 request, 0 lỗi, p95 263 ms, backend 2 lên 4 pod trong khoảng 40 giây (13/12 gần như y hệt).

**Stress test (tuỳ chọn, tìm giới hạn):** tăng dần số người dùng ảo, nghỉ 1 phút giữa các nấc. Cửa sổ 2 xem CPU từng pod:

```bash
while true; do clear; date +%T; kubectl -n devops-app top pods; echo; kubectl -n devops-app get hpa; sleep 5; done
```

```bash
bash scripts/loadtest.sh "http://$ALB" --vus 150 --duration 2m --context "$CTX"
bash scripts/loadtest.sh "http://$ALB" --vus 300 --duration 2m --context "$CTX"
bash scripts/loadtest.sh "http://$ALB" --vus 500 --duration 2m --context "$CTX"
```

Kết quả 17/12 (HPA tối đa 4 pod, 2 node `t3.small`):

| VU | Request/giây | p95 | Lỗi |
|---|---|---|---|
| 40 | 156 | 263 ms | 0 |
| 150 | 566 | 294 ms | 2 / 68.446 |
| 300 | 664 | 1,34 s | 1 / 80.985 |
| 500 | 644 | 2,49 s | 1 / 79.307 |

Nói: bão hoà ở khoảng 650 request/giây; quá mức đó hệ thống chậm dần (request xếp hàng) chứ không sập. Chỗ nghẽn là CPU backend (4 pod chạm `limits` 500m); RDS chỉ dùng tối đa 25% CPU. 1 VU gửi liên tục không nghỉ, nhiều hơn hẳn một người dùng thật. Mọi request cộng thêm khoảng 240 ms vì k6 chạy từ Việt Nam tới `us-east-1`.

---

## 5. Yêu cầu 4: Auto scaling

**Mức pod (HPA):** xem ngay trong lúc load test ở mục 4 (cột REPLICAS tăng từ 2 lên 4). Sau khi hết tải khoảng 5 phút thì giảm về 2.

```bash
kubectl -n devops-app describe hpa backend | tail -15     # các sự kiện SuccessfulRescale
```

**Mức node (Cluster Autoscaler):** tạo pod giữ chỗ để cụm hết chỗ.

Cửa sổ 2:

```bash
kubectl get nodes -w
```

Cửa sổ 1:

```bash
kubectl create deployment ca-demo --image=registry.k8s.io/pause:3.10 --replicas=0
kubectl set resources deployment ca-demo --requests=cpu=600m,memory=256Mi
kubectl scale deployment ca-demo --replicas=5
kubectl get pods -l app=ca-demo                           # 4 pod Running trên 2 node, 1 pod Pending
kubectl -n kube-system logs deploy/cluster-autoscaler --since=5m | grep -iE "unschedulable|Final scale-up plan|Setting asg"
# khoảng 1 phút sau: cửa sổ 2 hiện node thứ 3 -> Ready; pod Pending chuyển Running
kubectl get pods -l app=ca-demo -o wide

kubectl delete deployment ca-demo                         # dọn; node thừa bị rút sau khoảng 10 phút
kubectl get events -A --field-selector reason=ScaleDown   # xem lúc node bị rút (removed with drain)
```

Kết quả 17/12: pod Pending lúc 0 s → autoscaler quyết định thêm node ở giây thứ 11 → node mới đăng ký giây thứ 40 → pod chạy giây thứ 51. Rút node: đánh dấu, dời pod sang 2 node còn lại, xoá node trong khoảng 25 giây.

Nói: HPA thêm pod theo CPU; khi node hết chỗ, pod Pending, Cluster Autoscaler tăng Auto Scaling Group (tối đa 3 node, tối thiểu 2), và rút node vắng việc. Pod có annotation `cluster-autoscaler.kubernetes.io/safe-to-evict` vì `/tmp` (emptyDir) chỉ chứa file tạm, nhờ vậy node có pod ứng dụng vẫn rút được.

---

## 6. Yêu cầu 5: Self-healing

**Pod chết thì tự tạo lại:**

```bash
kubectl -n devops-app get pods -w                          # cửa sổ 2
for i in $(seq 1 30); do curl -s -o /dev/null -w "%{http_code} " "http://$ALB/api/health"; sleep 2; done; echo   # cửa sổ 3
kubectl -n devops-app delete pod -l app=backend --wait=false   # cửa sổ 1: xoá cả 2 pod backend
```

Kết quả 17/12: pod mới được tạo ngay trong giây đó, Ready sau 17 giây; pod cũ còn phục vụ thêm 15 giây (`preStop`) nên khoảng trống gần như bằng 0.

**Cập nhật phiên bản không làm rớt request** (rolling update, thay lần lượt từng pod):

```bash
for i in $(seq 1 60); do curl -s -o /dev/null -w "%{http_code} " "http://$ALB/api/health"; sleep 2; done; echo   # cửa sổ 3
kubectl -n devops-app rollout restart deploy/backend deploy/frontend                                         # cửa sổ 1
kubectl -n devops-app rollout status deploy/backend
```

Kết quả 17/12: 190/190 request trả 200 trong lúc thay cả 4 pod.

**Deploy image hỏng thì tự rollback** (`--atomic`):

```bash
helm -n devops-app upgrade devops-app k8s/helm-chart --reset-then-reuse-values \
  --set backend.image.tag=khong-ton-tai --atomic --timeout 2m
# khoảng 2 phút sau: "release devops-app has been rolled back due to atomic being set"
# KHÔNG bấm Ctrl+C trong 2 phút này
helm -n devops-app history devops-app | tail -3            # thấy bản lỗi (failed) và bản rollback (deployed, Rollback to ...)
curl -s "http://$ALB/api/health"; echo                    # ứng dụng vẫn chạy trong suốt quá trình
```

Nói: Job migrate chạy trước khi đổi pod, không kéo được image nên nâng cấp dừng ngay ở đó; pod đang phục vụ không bị đụng tới.

**Node bị rút (bảo trì) không làm sập ứng dụng** (PDB giữ ít nhất 1 pod):

```bash
NODE=$(kubectl -n devops-app get pod -l app=backend -o jsonpath='{.items[0].spec.nodeName}')
kubectl drain "$NODE" --ignore-daemonsets --delete-emptydir-data
kubectl -n devops-app get pods -o wide                     # pod dời sang node khác
kubectl uncordon "$NODE"
```

Nói thêm: liveness probe tự khởi động lại container treo; readiness probe gỡ pod khỏi ALB khi mất DB.

---

## 7. Gỡ toàn bộ (bắt buộc sau buổi)

```bash
bash scripts/teardown-eks.sh                    # gõ tên cluster nt548-group6 để xác nhận; 15-20 phút
bash scripts/aws-audit.sh                       # kiểm lại; tài nguyên dantophong-* không phải của nhóm, bỏ qua
kubectl config use-context docker-desktop       # trả kubectl về cụm local
```

---

## Sự cố nhanh

| Hiện tượng | Lệnh xem |
|---|---|
| Trang trả 503 ngay sau deploy | Chờ 1-2 phút cho ALB kiểm target; `kubectl -n devops-app get pods` |
| Pod `CreateContainerConfigError` | `kubectl -n devops-app describe externalsecret app-secrets`; `kubectl -n external-secrets logs deploy/external-secrets` |
| Pod Pending mãi, không thêm node | `kubectl -n kube-system logs deploy/cluster-autoscaler --since=10m`; đã tới 3 node chưa |
| Ingress không có địa chỉ | `kubectl -n kube-system logs deploy/aws-load-balancer-controller` |
| `terraform` báo state bị khoá | Có người khác đang chạy; chờ, không xoá lock tay |
| `curl` toàn ra `000` | `$ALB` rỗng trong cửa sổ đó: chạy lại lệnh gán `ALB`, kiểm bằng `echo $ALB` |
| `helm` báo `another operation (install/upgrade/rollback) is in progress`, hoặc `helm history` có dòng `pending-rollback` | Lệnh trước bị ngắt. `helm -n devops-app history devops-app` tìm bản `deployed` gần nhất (số N), rồi `helm -n devops-app rollback devops-app N --wait` và `kubectl -n devops-app delete job db-migrate --ignore-not-found` |
| Node thừa không bị rút | `kubectl -n kube-system logs deploy/cluster-autoscaler --since=10m \| grep "cannot be removed"` cho biết lý do |
