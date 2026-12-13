#!/usr/bin/env bash
# Kiểm NetworkPolicy bằng pod tạm: nguồn lạ phải bị chặn, đường đi hợp lệ phải thông.
#
# Dùng:   bash scripts/netpol-test.sh [--context CTX] [--namespace NS] [--base-url URL] [--cacert FILE] [--connect-to H:P:H2:P2]
#   --context    mặc định kind-nt548
#   --namespace  mặc định devops-app
#   --base-url   địa chỉ Ingress/ALB; mặc định theo context (kind-nt548, docker-desktop).
#                Trên kind đang bật TLS (local-up.sh --tls) thì tự dùng https và CA ở .tmp/
#   --cacert, --connect-to   như scripts/smoke-test.sh, cho Ingress HTTPS dùng chứng chỉ tự ký
# Thoát 0 nếu đạt hết, 1 nếu có mục sai, 2 nếu CNI của cluster không thực thi NetworkPolicy.
set -uo pipefail

CTX="kind-nt548"
NS="devops-app"
BASE_URL=""
CURL_EXTRA=()
CA_FILE="$(dirname "${BASH_SOURCE[0]}")/../.tmp/devops-local-ca.crt" # do local-up.sh --tls ghi ra

while [ $# -gt 0 ]; do
  case "$1" in
    --context) CTX="${2:?--context cần một giá trị}"; shift ;;
    --namespace) NS="${2:?--namespace cần một giá trị}"; shift ;;
    --base-url) BASE_URL="${2:?--base-url cần một giá trị}"; shift ;;
    --cacert) CURL_EXTRA+=(--cacert "${2:?--cacert cần đường dẫn file}" --ssl-revoke-best-effort); shift ;;
    --connect-to) CURL_EXTRA+=(--connect-to "${2:?--connect-to cần giá trị H:P:H2:P2}"); shift ;;
    -h | --help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Tham số lạ: $1" >&2; exit 1 ;;
  esac
  shift
done
if [ -z "$BASE_URL" ] && [ "$CTX" = kind-nt548 ]; then
  TLS_HOST="$(kubectl --context "$CTX" -n "$NS" get ingress devops-app-ingress     -o 'jsonpath={.spec.tls[0].hosts[0]}' 2> /dev/null)"
  if [ -n "$TLS_HOST" ]; then
    [ -f "$CA_FILE" ] || { echo "Ingress bật TLS nhưng không thấy $CA_FILE. Chạy: bash scripts/local-up.sh --tls" >&2; exit 1; }
    BASE_URL="https://$TLS_HOST:8443"
    # --ssl-revoke-best-effort: curl bản Schannel (Windows) cần cờ này với CA tự ký
    CURL_EXTRA=(--cacert "$CA_FILE" --ssl-revoke-best-effort --resolve "$TLS_HOST:8443:127.0.0.1")
  fi
fi
if [ -z "$BASE_URL" ]; then
  case "$CTX" in
    kind-nt548) BASE_URL="http://localhost:8088" ;;
    docker-desktop) BASE_URL="http://localhost" ;;
    *) echo "Context '$CTX' cần thêm --base-url" >&2; exit 1 ;;
  esac
fi
BASE_URL="${BASE_URL%/}"
for tool in kubectl curl; do
  command -v "$tool" > /dev/null 2>&1 || { echo "Thiếu '$tool'" >&2; exit 1; }
done
k() { kubectl --context "$CTX" "$@"; }
k -n "$NS" get service backend frontend > /dev/null || { echo "Chưa cài ứng dụng trong namespace $NS ($CTX)" >&2; exit 1; }

# PostgreSQL chỉ kiểm được khi chạy trong cluster; trên EKS đó là RDS (chặn bằng security group)
CHECK_DB=1
k -n "$NS" get deploy postgres > /dev/null 2>&1 || CHECK_DB=0

RUN_ID="$(date +%s)"
OUTSIDE="netpol-outside-$RUN_ID"   # namespace default, kẻ lạ
STRANGER="netpol-stranger-$RUN_ID" # cùng namespace với ứng dụng nhưng không thuộc tầng nào
AS_FRONT="netpol-frontend-$RUN_ID" # đóng vai pod frontend
AS_SEED="netpol-dbseed-$RUN_ID"    # đóng vai Job seed

cleanup() {
  k -n default delete pod -l netpol-test="$RUN_ID" --ignore-not-found --wait=false > /dev/null 2>&1
  k -n "$NS" delete pod -l netpol-test="$RUN_ID" --ignore-not-found --wait=false > /dev/null 2>&1
}
trap cleanup EXIT

make_pod() { # NAMESPACE TÊN NHÃN_APP
  k apply -f - > /dev/null <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: $2
  namespace: $1
  labels:
    app: $3
    netpol-test: "$RUN_ID"
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  terminationGracePeriodSeconds: 0
  securityContext:
    runAsNonRoot: true
    runAsUser: 65534
    runAsGroup: 65534
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: probe
      image: busybox:1.36
      command: ["sleep", "600"]
      # Không bao giờ Ready, nên pod mang nhãn app=frontend không bị Service frontend chuyển request tới
      readinessProbe:
        exec:
          command: ["false"]
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities:
          drop: ["ALL"]
      resources:
        requests: { cpu: 10m, memory: 16Mi }
        limits: { cpu: 100m, memory: 32Mi }
YAML
}

echo "Kiểm NetworkPolicy: context=$CTX namespace=$NS ingress=$BASE_URL"
PODS=("default $OUTSIDE netpol-outsider" "$NS $STRANGER netpol-stranger" "$NS $AS_FRONT frontend")
if [ "$CHECK_DB" -eq 1 ]; then PODS+=("$NS $AS_SEED db-seed"); fi
for spec in "${PODS[@]}"; do
  read -r pns pname plabel <<< "$spec"
  make_pod "$pns" "$pname" "$plabel" || { echo "Không tạo được pod $pname" >&2; exit 1; }
done
for spec in "${PODS[@]}"; do
  read -r pns pname _ <<< "$spec"
  k -n "$pns" wait --for=jsonpath='{.status.phase}'=Running "pod/$pname" --timeout=120s > /dev/null \
    || { echo "Pod $pname không chạy được" >&2; exit 1; }
done
sleep 5 # chờ CNI áp luật cho IP của pod mới

BACKEND="backend.$NS.svc.cluster.local"
FRONTEND="frontend.$NS.svc.cluster.local"
POSTGRES="postgres.$NS.svc.cluster.local"

# Nếu DNS hỏng thì mọi kết nối đều lỗi và trông như "bị chặn": phải loại trường hợp đó trước
for spec in "${PODS[@]}"; do
  read -r pns pname _ <<< "$spec"
  k -n "$pns" exec "$pname" -- nslookup -type=a "$BACKEND" > /dev/null 2>&1 \
    || { echo "Pod $pname không phân giải được $BACKEND: không kết luận được gì" >&2; exit 1; }
done

PASS=0
FAIL=0
SHOULD_BLOCK=0
LEAKED=0
ok() { printf '  \033[32mOK\033[0m    %s\n' "$*"; PASS=$((PASS + 1)); }
bad() { printf '  \033[31mFAIL\033[0m  %s\n' "$*"; FAIL=$((FAIL + 1)); }

# Kết quả một lần thử: 0 = nối được, 10 = hết giờ (gói tin bị chặn), 1 = lỗi khác (ghi vào PROBE_ERROR).
# Chỉ "hết giờ" mới được tính là bị chặn; lỗi khác (sai lệnh, sai tên) không chứng minh được gì.
PROBE_ERROR=""
classify() { # LỆNH...
  local out
  PROBE_ERROR=""
  out="$("$@" 2>&1)" && return 0
  case "$out" in *"timed out"*) return 10 ;; esac
  PROBE_ERROR="${out%%$'
'*}"
  return 1
}
# Không dùng đường dẫn như /dev/null làm tham số trong pod: Git Bash trên Windows đổi nó thành `nul`.
http_probe() { classify k -n "$1" exec "$2" -- wget -q -T 5 -O - "$3"; }   # NS POD URL
tcp_probe() { classify k -n "$1" exec "$2" -- nc -v -z -w 5 "$3" "$4"; }   # NS POD HOST CỔNG

expect_blocked() { # NHÃN LỆNH...
  local label="$1" rc=0
  shift
  SHOULD_BLOCK=$((SHOULD_BLOCK + 1))
  "$@" || rc=$?
  case "$rc" in
    0)
      LEAKED=$((LEAKED + 1))
      bad "$label: KẾT NỐI ĐƯỢC (phải bị chặn)"
      ;;
    10) ok "$label: bị chặn" ;;
    *) bad "$label: lỗi khác, không kết luận được: $PROBE_ERROR" ;;
  esac
}

expect_allowed() { # NHÃN LỆNH...
  local label="$1"
  shift
  for _ in 1 2 3; do
    if "$@"; then
      ok "$label: thông"
      return 0
    fi
    sleep 3
  done
  bad "$label: KHÔNG kết nối được (phải thông)${PROBE_ERROR:+: $PROBE_ERROR}"
}

echo
echo "Đường đi hợp lệ"
expect_allowed "pod frontend -> backend:8000" http_probe "$NS" "$AS_FRONT" "http://$BACKEND:8000/api/live"
if [ "$CHECK_DB" -eq 1 ]; then
  expect_allowed "pod db-seed -> postgres:5432" tcp_probe "$NS" "$AS_SEED" "$POSTGRES" 5432
fi
host_get() {
  PROBE_ERROR=""
  [ "$(curl -s -o /dev/null -m 10 -w '%{http_code}' "${CURL_EXTRA[@]}" "$1")" = 200 ]
}
expect_allowed "Ingress -> frontend (GET /)" host_get "$BASE_URL/"
expect_allowed "Ingress -> backend -> database (GET /api/health)" host_get "$BASE_URL/api/health"

echo
echo "Nguồn không được phép"
expect_blocked "pod lạ (default) -> backend:8000" http_probe default "$OUTSIDE" "http://$BACKEND:8000/api/live"
expect_blocked "pod lạ (default) -> frontend:80" http_probe default "$OUTSIDE" "http://$FRONTEND:80/healthz"
expect_blocked "pod lạ ($NS) -> backend:8000" http_probe "$NS" "$STRANGER" "http://$BACKEND:8000/api/live"
if [ "$CHECK_DB" -eq 1 ]; then
  expect_blocked "pod lạ (default) -> postgres:5432" tcp_probe default "$OUTSIDE" "$POSTGRES" 5432
  expect_blocked "pod frontend -> postgres:5432" tcp_probe "$NS" "$AS_FRONT" "$POSTGRES" 5432
else
  echo "  (bỏ qua PostgreSQL: không chạy trong cluster này)"
fi

echo
if [ "$SHOULD_BLOCK" -eq "$LEAKED" ]; then
  printf '\033[1;31mCNI của cluster này KHÔNG thực thi NetworkPolicy\033[0m: mọi kết nối lẽ ra bị chặn đều thông.\n'
  echo "(Kubernetes của Docker Desktop là như vậy. Dùng kind; trên EKS phải bật enableNetworkPolicy của VPC CNI.)"
  exit 2
fi
if [ "$FAIL" -gt 0 ]; then
  printf '\033[1;31mNETWORKPOLICY KHÔNG ĐẠT: %d đạt, %d lỗi\033[0m\n' "$PASS" "$FAIL"
  exit 1
fi
printf '\033[1;32mNETWORKPOLICY ĐẠT: %d kiểm tra\033[0m\n' "$PASS"
