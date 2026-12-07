#!/usr/bin/env bash
# Cài Prometheus và Grafana (kube-prometheus-stack), dashboard và cảnh báo của ứng dụng.
# Chạy được trên cluster kind (sau scripts/local-up.sh) lẫn EKS (sau scripts/deploy-eks.sh).
#
# Dùng:   bash scripts/setup-monitoring.sh --context CTX [--uninstall]
#   --context CTX   (bắt buộc) context kubectl của cluster cần cài
#   --uninstall     gỡ Prometheus, Grafana và đóng lại NetworkPolicy
# Cần: kubectl, helm, curl, python3. Ứng dụng devops-app phải được cài trước.
# Mật khẩu Grafana sinh ngẫu nhiên, lưu trong Secret monitoring/grafana-admin, không in ra.
# Grafana và Prometheus không có Ingress: chỉ truy cập qua `kubectl port-forward`.
# Chạy lại nhiều lần an toàn.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

KPS_CHART="oci://ghcr.io/prometheus-community/charts/kube-prometheus-stack"
KPS_CHART_VERSION="${KPS_CHART_VERSION:-94.4.2}"
MON_NS="monitoring"
MON_RELEASE="monitoring"
APP_NS="devops-app" # trùng namespace trong deploy/monitoring/
APP_RELEASE="devops-app"
GRAFANA_SECRET="grafana-admin"
PROM_SERVICE="$MON_RELEASE-kube-prometheus-prometheus"
CTX=""
UNINSTALL=0

usage() {
  sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --context) CTX="${2:?--context cần một giá trị}"; shift ;;
    --uninstall) UNINSTALL=1 ;;
    -h | --help) usage 0 ;;
    *) echo "Tham số lạ: $1" >&2; usage 1 ;;
  esac
  shift
done
[ -n "$CTX" ] || { echo "Thiếu --context" >&2; usage 1; }

log() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31mLỖI: %s\033[0m\n' "$*" >&2; exit 1; }
k() { kubectl --context "$CTX" "$@"; }
h() { helm --kube-context "$CTX" "$@"; }

for tool in kubectl helm curl python3; do
  command -v "$tool" > /dev/null 2>&1 || die "Thiếu '$tool' trong PATH"
done
kubectl config get-contexts -o name | grep -qx "$CTX" || die "Không có context '$CTX'"
k get nodes > /dev/null || die "Không kết nối được cluster của context '$CTX'"

# Cache của Helm để trong .tmp/ (đã gitignore), như scripts/local-up.sh
export HELM_REPOSITORY_CONFIG=".tmp/helm/repositories.yaml"
export HELM_REPOSITORY_CACHE=".tmp/helm/cache"
mkdir -p "$HELM_REPOSITORY_CACHE"

# Chỉ đổi đúng một giá trị của release ứng dụng; mọi giá trị lần cài trước được giữ lại.
set_app_scraping() { # true|false
  h upgrade "$APP_RELEASE" charts/devops-app --namespace "$APP_NS" --reset-then-reuse-values \
    --set networkPolicy.monitoring.enabled="$1" --wait --timeout 8m > /dev/null
}

if [ "$UNINSTALL" -eq 1 ]; then
  log "Gỡ giám sát khỏi $CTX"
  if k get crd servicemonitors.monitoring.coreos.com > /dev/null 2>&1; then
    k delete -k deploy/monitoring --ignore-not-found
  fi
  h uninstall "$MON_RELEASE" --namespace "$MON_NS" --ignore-not-found --wait
  # Service này do operator tạo lúc chạy, `helm uninstall` không biết tới
  k -n kube-system delete service "$MON_RELEASE-kube-prometheus-kubelet" --ignore-not-found
  k delete namespace "$MON_NS" --ignore-not-found --timeout=180s
  if h status "$APP_RELEASE" --namespace "$APP_NS" > /dev/null 2>&1; then
    set_app_scraping false
  fi
  echo "Đã gỡ. CRD *.monitoring.coreos.com được giữ lại (Helm không xoá CRD)."
  exit 0
fi

h status "$APP_RELEASE" --namespace "$APP_NS" > /dev/null 2>&1 \
  || die "Chưa cài ứng dụng ($APP_RELEASE trong namespace $APP_NS). Cài ứng dụng trước."

# ---------- 1. Namespace và mật khẩu Grafana ----------
log "Namespace $MON_NS và Secret $GRAFANA_SECRET"
k get namespace "$MON_NS" > /dev/null 2>&1 || k create namespace "$MON_NS"
if k -n "$MON_NS" get secret "$GRAFANA_SECRET" > /dev/null 2>&1; then
  echo "Secret $GRAFANA_SECRET đã có, giữ nguyên"
else
  # Manifest đi qua stdin: mật khẩu không xuất hiện trong file hay danh sách tiến trình
  PASSWORD="$(python3 -c 'import secrets,sys; sys.stdout.write(secrets.token_urlsafe(18))')"
  k create -f - > /dev/null <<YAML
apiVersion: v1
kind: Secret
metadata:
  name: $GRAFANA_SECRET
  namespace: $MON_NS
type: Opaque
stringData:
  admin-user: "admin"
  admin-password: "$PASSWORD"
YAML
  unset PASSWORD
  echo "Đã tạo Secret $GRAFANA_SECRET với mật khẩu ngẫu nhiên (không in)"
fi

# ---------- 2. kube-prometheus-stack ----------
log "Cài kube-prometheus-stack $KPS_CHART_VERSION (lần đầu mất vài phút để tải image)"
h upgrade --install "$MON_RELEASE" "$KPS_CHART" --version "$KPS_CHART_VERSION" \
  --namespace "$MON_NS" -f deploy/monitoring/values.yaml --wait --timeout 10m > /dev/null

# ---------- 3. ServiceMonitor, cảnh báo, dashboard ----------
log "Áp dụng deploy/monitoring (ServiceMonitor, cảnh báo, dashboard)"
k apply -k deploy/monitoring

# ---------- 4. NetworkPolicy ----------
log "Cho namespace $MON_NS đọc /metrics của backend"
set_app_scraping true

# ---------- 5. Kiểm tra ----------
log "Chờ Prometheus sẵn sàng"
# StatefulSet do operator tạo sau khi Helm đã xong, nên --wait ở trên không chờ nó
for _ in $(seq 1 60); do
  [ -n "$(k -n "$MON_NS" get statefulset -l app.kubernetes.io/name=prometheus -o name)" ] && break
  sleep 2
done
PROM_STS="$(k -n "$MON_NS" get statefulset -l app.kubernetes.io/name=prometheus -o name)"
[ -n "$PROM_STS" ] || die "Operator chưa tạo Prometheus. Xem: kubectl --context $CTX -n $MON_NS get prometheus,pods"
k -n "$MON_NS" rollout status "$PROM_STS" --timeout=300s

TMP="$(mktemp -d)"
PF_PID=""
cleanup() {
  if [ -n "$PF_PID" ]; then kill "$PF_PID" > /dev/null 2>&1 || true; fi
  rm -rf "$TMP"
}
trap cleanup EXIT

# Cổng ":9090" bỏ trống phía trái để kubectl tự chọn cổng còn trống trên máy
# Gọi kubectl trực tiếp (không qua hàm k) để $! là đúng tiến trình cần tắt
kubectl --context "$CTX" -n "$MON_NS" port-forward "service/$PROM_SERVICE" :9090 > "$TMP/port-forward.log" 2>&1 &
PF_PID=$!
PORT=""
for _ in $(seq 1 30); do
  PORT="$(sed -n 's/^Forwarding from 127\.0\.0\.1:\([0-9]*\) .*/\1/p' "$TMP/port-forward.log")"
  [ -n "$PORT" ] && break
  sleep 1
done
[ -n "$PORT" ] || die "port-forward tới Prometheus không được: $(cat "$TMP/port-forward.log")"
PROM="http://127.0.0.1:$PORT"

# In "số target up / tổng số target" của backend
backend_targets() {
  curl -s -m 10 -G "$PROM/api/v1/query" --data-urlencode "query=up{namespace=\"$APP_NS\",job=\"backend\"}" \
    | python3 -c 'import json,sys
r = json.load(sys.stdin)["data"]["result"]
sys.stdout.write("%d/%d" % (sum(x["value"][1] == "1" for x in r), len(r)))'
}
echo "Chờ Prometheus đọc được /metrics của mọi pod backend"
READY_PODS="$(k -n "$APP_NS" get deployment backend -o 'jsonpath={.status.readyReplicas}')"
[ "${READY_PODS:-0}" -gt 0 ] || die "Không có pod backend nào Ready. Xem: kubectl --context $CTX -n $APP_NS get pods"
STATE="0/0"
ALL_UP=0
for _ in $(seq 1 60); do
  STATE="$(backend_targets 2> /dev/null || echo 0/0)"
  # Mỗi pod được scrape lần đầu ở một thời điểm khác nhau: chờ đủ số pod, không dừng ở pod đầu tiên
  if [ "${STATE%/*}" = "${STATE#*/}" ] && [ "${STATE%/*}" -ge "$READY_PODS" ]; then
    ALL_UP=1
    break
  fi
  sleep 3
done
[ "$ALL_UP" -eq 1 ] \
  || die "Target backend chưa up đủ (up/tổng = $STATE, pod Ready = $READY_PODS). Image backend phải có /metrics: build và deploy lại ứng dụng, rồi xem trang /targets của Prometheus."
echo "Target backend: $STATE up"

RULES=0
for _ in $(seq 1 40); do
  RULES="$(curl -s -m 10 "$PROM/api/v1/rules" | python3 -c 'import json,sys
groups = json.load(sys.stdin)["data"]["groups"]
sys.stdout.write(str(sum(len(g["rules"]) for g in groups if g["name"] == "devops-app")))' 2> /dev/null || echo 0)"
  [ "$RULES" -gt 0 ] && break
  sleep 3
done
[ "$RULES" -gt 0 ] || die "Prometheus chưa nạp nhóm cảnh báo devops-app"
echo "Cảnh báo của ứng dụng: $RULES"

printf '\nXong sau %d phút %d giây.\n' $((SECONDS / 60)) $((SECONDS % 60))
cat <<EOF
Grafana:     kubectl --context $CTX -n $MON_NS port-forward service/$MON_RELEASE-grafana 3000:80
             http://localhost:3000, dashboard "DevOps App", tài khoản admin
Mật khẩu:    kubectl --context $CTX -n $MON_NS get secret $GRAFANA_SECRET -o jsonpath='{.data.admin-password}' | base64 -d; echo
Prometheus:  kubectl --context $CTX -n $MON_NS port-forward service/$PROM_SERVICE 9090:9090
             http://localhost:9090/alerts
Gỡ:          bash scripts/setup-monitoring.sh --context $CTX --uninstall
EOF
