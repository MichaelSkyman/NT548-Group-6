#!/usr/bin/env bash
# Dựng toàn bộ hệ thống ở local bằng một lệnh: cluster, Traefik, metrics-server, PostgreSQL, ứng dụng.
#
# Dùng:   bash scripts/local-up.sh [--target kind|docker-desktop] [--skip-build] [--tls]
#   --target kind             (mặc định) cluster 3 node theo k8s/local-cluster/kind/cluster.yaml, http://localhost:8088
#   --target docker-desktop   Kubernetes có sẵn của Docker Desktop, http://localhost
#   --skip-build              dùng image nt548-backend:dev và nt548-frontend:dev đã build sẵn
#   --tls                     (chỉ kind) HTTPS ở https://devops.localhost:8443 bằng cert-manager và CA tự ký
# Cần: docker, kubectl, helm, curl, python3. Target kind cần thêm kind (trong PATH, ở .tmp/bin hoặc biến KIND).
# Secret của ứng dụng lấy từ .env.k8s.local (tự tạo giá trị ngẫu nhiên nếu chưa có).
# Chạy lại nhiều lần an toàn. Gỡ: bash scripts/local-down.sh
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

TRAEFIK_CHART_VERSION="${TRAEFIK_CHART_VERSION:-42.4.1}"
METRICS_SERVER_CHART_VERSION="${METRICS_SERVER_CHART_VERSION:-3.14.0}"
CERT_MANAGER_CHART_VERSION="${CERT_MANAGER_CHART_VERSION:-v1.21.3}"
TLS_HOST="devops.localhost"
CA_FILE=".tmp/devops-local-ca.crt"             # chỉ chứa chứng chỉ CA (công khai), không có khoá riêng
SECRETS_FILE="${SECRETS_FILE:-.env.k8s.local}" # bị .gitignore chặn (.env.*)
CLUSTER="nt548"                                # trùng `name` trong k8s/local-cluster/kind/cluster.yaml
NS="devops-app"                                # trùng namespace trong k8s/local-cluster/postgres/postgres.yaml
RELEASE="devops-app"
TARGET="kind"
SKIP_BUILD=0
TLS=0

usage() {
  sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --target) TARGET="${2:?--target cần giá trị kind hoặc docker-desktop}"; shift ;;
    --skip-build) SKIP_BUILD=1 ;;
    --tls) TLS=1 ;;
    -h | --help) usage 0 ;;
    *) echo "Tham số lạ: $1" >&2; usage 1 ;;
  esac
  shift
done

log() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31mLỖI: %s\033[0m\n' "$*" >&2; exit 1; }

# Context luôn suy ra từ target và truyền tường minh, để không bao giờ chạy nhầm vào EKS.
case "$TARGET" in
  kind) CTX="kind-$CLUSTER"; VALUES="values-kind.yaml"; BASE_URL="http://localhost:8088" ;;
  docker-desktop) CTX="docker-desktop"; VALUES="values-local.yaml"; BASE_URL="http://localhost" ;;
  *) die "--target phải là kind hoặc docker-desktop" ;;
esac
APP_ARGS=()
SMOKE_ARGS=()
if [ "$TLS" -eq 1 ]; then
  # Docker Desktop giữ nguyên Traefik người dùng đang có, nên không bật redirect ở đó
  [ "$TARGET" = kind ] || die "--tls chỉ dùng với --target kind"
  BASE_URL="https://$TLS_HOST:8443"
  APP_ARGS=(--set ingress.host="$TLS_HOST" --set ingress.tls.enabled=true
    --set ingress.tls.clusterIssuer=devops-local-ca)
  SMOKE_ARGS=(--cacert "$CA_FILE" --resolve "$TLS_HOST:8443:127.0.0.1")
fi
k() { kubectl --context "$CTX" "$@"; }
h() { helm --kube-context "$CTX" "$@"; }

# Cache và danh sách repo của Helm để trong .tmp/ (đã gitignore), không đụng cấu hình Helm của máy
export HELM_REPOSITORY_CONFIG=".tmp/helm/repositories.yaml"
export HELM_REPOSITORY_CACHE=".tmp/helm/cache"
mkdir -p "$HELM_REPOSITORY_CACHE"

# ---------- 1. Công cụ ----------
log "Kiểm tra công cụ"
for tool in docker kubectl helm curl python3 base64; do
  command -v "$tool" > /dev/null 2>&1 || die "Thiếu '$tool' trong PATH"
done
docker info > /dev/null 2>&1 || die "Docker daemon không chạy"
if [ "$TARGET" = kind ]; then
  if [ -z "${KIND:-}" ]; then
    if command -v kind > /dev/null 2>&1; then
      KIND=kind
    elif [ -x .tmp/bin/kind.exe ]; then
      KIND=.tmp/bin/kind.exe
    elif [ -x .tmp/bin/kind ]; then
      KIND=.tmp/bin/kind
    else
      die "Thiếu kind. Tải bản v0.33.0 từ https://github.com/kubernetes-sigs/kind/releases (kiểm SHA256) vào .tmp/bin/"
    fi
  fi
else
  kubectl config get-contexts -o name | grep -qx "$CTX" || die "Không có context '$CTX'. Bật Kubernetes trong Docker Desktop."
fi

# ---------- 2. Cluster ----------
if [ "$TARGET" = kind ]; then
  if "$KIND" get clusters 2> /dev/null | grep -qx "$CLUSTER"; then
    log "Cluster kind '$CLUSTER' đã có"
    mapfile -t STOPPED < <(docker ps -aq --filter "label=io.x-k8s.kind.cluster=$CLUSTER" --filter status=exited)
    if [ "${#STOPPED[@]}" -gt 0 ]; then
      echo "Bật lại ${#STOPPED[@]} node đang tắt"
      docker start "${STOPPED[@]}" > /dev/null
    fi
  else
    log "Tạo cluster kind '$CLUSTER' (1 control-plane, 2 worker)"
    PREVIOUS_CTX="$(kubectl config current-context 2> /dev/null || true)"
    "$KIND" create cluster --config k8s/local-cluster/kind/cluster.yaml --wait 180s
    # kind tự chuyển context hiện tại sang cluster mới; trả lại như cũ
    if [ -n "$PREVIOUS_CTX" ]; then kubectl config use-context "$PREVIOUS_CTX" > /dev/null; fi
  fi
fi
for _ in $(seq 1 30); do
  k get nodes > /dev/null 2>&1 && break
  sleep 2
done
k wait --for=condition=Ready node --all --timeout=180s

# ---------- 3. Image ----------
if [ "$SKIP_BUILD" -eq 0 ]; then
  log "Build image"
  docker build -t nt548-backend:dev backend
  docker build -t nt548-frontend:dev frontend
fi
# Tag theo nội dung image: build ra image khác thì Deployment tự rolling update, không đổi thì giữ nguyên
image_tag() {
  local id
  id="$(docker image inspect --format '{{.Id}}' "$1")" || die "Chưa có image $1 (bỏ --skip-build)"
  id="${id#sha256:}"
  printf 'local-%s' "${id:0:12}"
}
BACKEND_TAG="$(image_tag nt548-backend:dev)"
FRONTEND_TAG="$(image_tag nt548-frontend:dev)"
docker tag nt548-backend:dev "nt548-backend:$BACKEND_TAG"
docker tag nt548-frontend:dev "nt548-frontend:$FRONTEND_TAG"
if [ "$TARGET" = kind ]; then
  log "Nạp image vào các node kind"
  # Đi qua file trong .tmp/ thay cho `kind load docker-image`, vốn ghi file tạm vào ổ hệ thống
  ARCHIVE=".tmp/kind-images.tar"
  trap 'rm -f "$ARCHIVE"' EXIT
  docker save -o "$ARCHIVE" "nt548-backend:$BACKEND_TAG" "nt548-frontend:$FRONTEND_TAG"
  "$KIND" load image-archive "$ARCHIVE" --name "$CLUSTER"
  rm -f "$ARCHIVE"
fi

# ---------- 4. Traefik và metrics-server ----------
install_addon() { # RELEASE NAMESPACE CHART REPO VERSION [tham số helm...]
  local release="$1" ns="$2" chart="$3" repo="$4" version="$5"
  shift 5
  # Docker Desktop: release đã cài thì để nguyên, không ghi đè cấu hình người dùng đang có
  if [ "$TARGET" = docker-desktop ] && h status "$release" -n "$ns" > /dev/null 2>&1; then
    echo "$release đã có, giữ nguyên"
    return 0
  fi
  h upgrade --install "$release" "$chart" --repo "$repo" --version "$version" \
    --namespace "$ns" --create-namespace --wait --timeout 5m "$@" > /dev/null
  echo "$release $version: đã cài"
}
log "Cài Traefik và metrics-server"
if [ "$TARGET" = kind ]; then
  TRAEFIK_ARGS=(-f k8s/local-cluster/kind/traefik-values.yaml)
  if [ "$TLS" -eq 1 ]; then TRAEFIK_ARGS+=(-f k8s/local-cluster/kind/traefik-tls-values.yaml); fi
  METRICS_ARGS=(-f k8s/local-cluster/kind/metrics-server-values.yaml)
else
  TRAEFIK_ARGS=()
  METRICS_ARGS=(--set "args={--kubelet-insecure-tls}")
fi
install_addon traefik traefik traefik https://traefik.github.io/charts "$TRAEFIK_CHART_VERSION" "${TRAEFIK_ARGS[@]}"
install_addon metrics-server kube-system metrics-server https://kubernetes-sigs.github.io/metrics-server/ \
  "$METRICS_SERVER_CHART_VERSION" "${METRICS_ARGS[@]}"

if [ "$TLS" -eq 1 ]; then
  log "Cài cert-manager $CERT_MANAGER_CHART_VERSION và CA local"
  h upgrade --install cert-manager oci://quay.io/jetstack/charts/cert-manager \
    --version "$CERT_MANAGER_CHART_VERSION" --namespace cert-manager --create-namespace \
    -f k8s/local-cluster/kind/cert-manager-values.yaml --wait --timeout 5m > /dev/null
  # Webhook của cert-manager có thể cần thêm vài giây sau khi pod đã Ready
  for attempt in $(seq 1 30); do
    k apply -f k8s/local-cluster/https-local-ca/local-ca.yaml > /dev/null 2>&1 && break
    [ "$attempt" -lt 30 ] || k apply -f k8s/local-cluster/https-local-ca/local-ca.yaml
    sleep 3
  done
  k wait --for=condition=Ready clusterissuer/devops-local-ca --timeout=120s
fi

# ---------- 5. Namespace, Secret, PostgreSQL ----------
log "Namespace $NS và Secret app-secrets"
k get namespace "$NS" > /dev/null 2>&1 || k create namespace "$NS"
if k -n "$NS" get secret app-secrets > /dev/null 2>&1; then
  # Không ghi đè: mật khẩu DB đã nằm trong volume của PostgreSQL
  echo "Secret app-secrets đã có, giữ nguyên"
else
  if [ ! -f "$SECRETS_FILE" ]; then
    # sys.stdout.write thay cho print: Python trên Windows sẽ chèn thêm ký tự CR
    random() { python3 -c 'import secrets,sys; sys.stdout.write(secrets.token_urlsafe(int(sys.argv[1])))' "$1"; }
    (
      umask 077
      {
        echo "DB_USER=devops_app"
        echo "DB_PASSWORD=$(random 24)"
        echo "SECRET_KEY=$(random 48)"
        echo "JWT_SECRET_KEY=$(random 48)"
        echo "ADMIN_USERNAME=admin"
        echo "ADMIN_PASSWORD=$(random 18)"
      } > "$SECRETS_FILE"
    )
    echo "Đã tạo $SECRETS_FILE với giá trị ngẫu nhiên (không in). Mật khẩu admin nằm trong file này."
  fi
  k -n "$NS" create secret generic app-secrets --from-env-file="$SECRETS_FILE"
fi

log "PostgreSQL"
k apply -f k8s/local-cluster/postgres/postgres.yaml
k -n "$NS" rollout status deploy/postgres --timeout=240s

# ---------- 6. Ứng dụng ----------
# Đã cài giám sát (setup-monitoring.sh) thì giữ NetworkPolicy mở cho Prometheus
if h status monitoring --namespace monitoring > /dev/null 2>&1; then
  APP_ARGS+=(--set networkPolicy.monitoring.enabled=true)
fi
log "Cài chart $RELEASE ($VALUES, backend $BACKEND_TAG, frontend $FRONTEND_TAG)"
h upgrade --install "$RELEASE" k8s/helm-chart \
  --namespace "$NS" \
  -f "k8s/helm-chart/$VALUES" \
  --set-string backend.image.tag="$BACKEND_TAG" \
  --set-string frontend.image.tag="$FRONTEND_TAG" \
  "${APP_ARGS[@]}" \
  --wait --timeout 8m > /dev/null
k -n "$NS" get pods -o wide

if [ "$TLS" -eq 1 ]; then
  log "Chờ chứng chỉ và lấy CA"
  # cert-manager tạo Certificate (trùng tên Secret) sau khi thấy Ingress
  for _ in $(seq 1 30); do
    k -n "$NS" get certificate devops-app-tls > /dev/null 2>&1 && break
    sleep 2
  done
  k -n "$NS" wait --for=condition=Ready certificate/devops-app-tls --timeout=120s
  k -n cert-manager get secret devops-local-ca -o 'jsonpath={.data.tls\.crt}' | base64 -d > "$CA_FILE"
  grep -q 'BEGIN CERTIFICATE' "$CA_FILE" || die "Không lấy được chứng chỉ CA"
fi

# ---------- 7. Smoke test ----------
log "Smoke test $BASE_URL"
# Đọc tài khoản admin từ Secret trong subshell: không export ra ngoài, không in ra màn hình
(
  secret_value() { k -n "$NS" get secret app-secrets -o "jsonpath={.data.$1}" | base64 -d; }
  ADMIN_USERNAME="$(secret_value ADMIN_USERNAME)"
  ADMIN_PASSWORD="$(secret_value ADMIN_PASSWORD)"
  export ADMIN_USERNAME ADMIN_PASSWORD
  bash scripts/smoke-test.sh "$BASE_URL" --wait 180 "${SMOKE_ARGS[@]}"
)

if [ "$TLS" -eq 1 ]; then
  log "Kiểm chuyển hướng HTTP sang HTTPS"
  REDIRECT="$(curl -s -o /dev/null -m 10 --resolve "$TLS_HOST:8088:127.0.0.1" \
    -w '%{http_code} %{redirect_url}' "http://$TLS_HOST:8088/")"
  case "$REDIRECT" in
    "30"[1278]" $BASE_URL/") echo "http://$TLS_HOST:8088/ -> $REDIRECT" ;;
    *) die "HTTP không chuyển sang HTTPS đúng: nhận '$REDIRECT'" ;;
  esac
fi

printf '\nXong sau %d phút %d giây.\n' $((SECONDS / 60)) $((SECONDS % 60))
echo "Ứng dụng:      $BASE_URL"
echo "kubectl:       kubectl --context $CTX -n $NS get pods -o wide"
if [ "$TARGET" = kind ]; then echo "NetworkPolicy: bash scripts/netpol-test.sh"; fi
echo "Giám sát:      bash scripts/setup-monitoring.sh --context $CTX"
if [ "$TLS" -eq 1 ]; then echo "CA local:      $CA_FILE (trình duyệt cảnh báo là đúng với CA tự ký)"; fi
echo "Gỡ:            bash scripts/local-down.sh --target $TARGET"
