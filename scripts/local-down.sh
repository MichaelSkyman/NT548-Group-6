#!/usr/bin/env bash
# Gỡ môi trường local do scripts/local-up.sh dựng.
#
# Dùng:   bash scripts/local-down.sh [--target kind|docker-desktop] [--yes]
#   --target kind             (mặc định) xoá cả cluster kind, kể cả dữ liệu PostgreSQL trong đó
#   --target docker-desktop   gỡ release và namespace devops-app (mất dữ liệu); giữ Traefik, metrics-server
#   --yes                     không hỏi xác nhận (chỉ áp dụng cho docker-desktop)
# File .env.k8s.local được giữ lại.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

CLUSTER="nt548"
NS="devops-app"
RELEASE="devops-app"
TARGET="kind"
ASSUME_YES=0

usage() {
  sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --target) TARGET="${2:?--target cần giá trị kind hoặc docker-desktop}"; shift ;;
    --yes) ASSUME_YES=1 ;;
    -h | --help) usage 0 ;;
    *) echo "Tham số lạ: $1" >&2; usage 1 ;;
  esac
  shift
done

die() { printf '\033[1;31mLỖI: %s\033[0m\n' "$*" >&2; exit 1; }

case "$TARGET" in
  kind)
    if [ -z "${KIND:-}" ]; then
      if command -v kind > /dev/null 2>&1; then
        KIND=kind
      elif [ -x .tmp/bin/kind.exe ]; then
        KIND=.tmp/bin/kind.exe
      elif [ -x .tmp/bin/kind ]; then
        KIND=.tmp/bin/kind
      else
        die "Thiếu kind (PATH, .tmp/bin hoặc biến KIND)"
      fi
    fi
    if "$KIND" get clusters 2> /dev/null | grep -qx "$CLUSTER"; then
      "$KIND" delete cluster --name "$CLUSTER"
    else
      echo "Không có cluster kind '$CLUSTER', không có gì để xoá."
    fi
    ;;
  docker-desktop)
    if [ "$ASSUME_YES" -eq 0 ]; then
      printf "Gỡ release và namespace '%s' trên docker-desktop, MẤT dữ liệu PostgreSQL. Gõ 'yes' để tiếp tục: " "$NS"
      read -r answer || answer=""
      [ "$answer" = "yes" ] || die "Đã huỷ"
    fi
    if helm --kube-context docker-desktop status "$RELEASE" -n "$NS" > /dev/null 2>&1; then
      helm --kube-context docker-desktop uninstall "$RELEASE" -n "$NS" --wait
    fi
    kubectl --context docker-desktop delete namespace "$NS" --ignore-not-found
    ;;
  *) die "--target phải là kind hoặc docker-desktop" ;;
esac
