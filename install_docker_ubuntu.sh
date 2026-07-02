#!/usr/bin/env bash
set -euo pipefail

log() {
  echo
  echo "==== $* ===="
}

info() {
  echo "[INFO] $*"
}

warn() {
  echo "[WARN] $*"
}

die() {
  echo "[ERROR] $*" >&2
  exit 1
}

if [ "${EUID}" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
  TARGET_USER="${SUDO_USER}"
else
  TARGET_USER="$(id -un)"
fi

if [ "${EUID}" -ne 0 ]; then
  SUDO="sudo"
else
  SUDO=""
fi

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "缺少命令: $1"
}

check_system() {
  log "检查系统"

  [ -f /etc/os-release ] || die "未找到 /etc/os-release，无法判断系统"
  # shellcheck disable=SC1091
  . /etc/os-release

  if [ "${ID:-}" != "ubuntu" ]; then
    die "当前系统不是 Ubuntu: ID=${ID:-unknown}"
  fi

  ARCH="$(dpkg --print-architecture)"
  CODENAME="${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}"

  [ -n "${CODENAME}" ] || die "无法识别 Ubuntu codename"

  case "${ARCH}" in
    amd64|arm64|armhf)
      ;;
    *)
      die "Docker 官方源不支持或未验证此架构: ${ARCH}"
      ;;
  esac

  info "系统: ${PRETTY_NAME:-Ubuntu}"
  info "架构: ${ARCH}"
  info "Codename: ${CODENAME}"
  info "目标用户: ${TARGET_USER}"
}

wait_for_apt_lock() {
  log "检查 apt/dpkg 锁"

  local waited=0
  local max_wait=300

  while fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 || \
        fuser /var/lib/dpkg/lock >/dev/null 2>&1 || \
        fuser /var/lib/apt/lists/lock >/dev/null 2>&1; do
    if [ "${waited}" -ge "${max_wait}" ]; then
      warn "apt/dpkg 锁等待超过 ${max_wait}s。请检查是否有其他 apt 进程正在运行。"
      ps aux | grep -E 'apt|dpkg|unattended' | grep -v grep || true
      die "apt/dpkg 被占用，安装中止"
    fi

    info "检测到 apt/dpkg 正在运行，等待 5s..."
    sleep 5
    waited=$((waited + 5))
  done
}

install_prerequisites() {
  log "安装依赖"

  $SUDO apt-get update
  $SUDO apt-get install -y ca-certificates curl
}

add_docker_repo() {
  log "配置 Docker 官方 apt 源"

  $SUDO install -m 0755 -d /etc/apt/keyrings

  if [ ! -f /etc/apt/keyrings/docker.asc ]; then
    $SUDO curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  else
    info "Docker GPG key 已存在，跳过下载"
  fi

  $SUDO chmod a+r /etc/apt/keyrings/docker.asc

  $SUDO tee /etc/apt/sources.list.d/docker.sources >/dev/null <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: ${CODENAME}
Components: stable
Architectures: ${ARCH}
Signed-By: /etc/apt/keyrings/docker.asc
EOF

  info "Docker apt 源已写入 /etc/apt/sources.list.d/docker.sources"
}

install_docker() {
  log "安装 Docker Engine"

  $SUDO apt-get update
  $SUDO apt-get install -y \
    docker-ce \
    docker-ce-cli \
    containerd.io \
    docker-buildx-plugin \
    docker-compose-plugin
}

enable_docker() {
  log "启动 Docker"

  $SUDO systemctl enable --now docker
  $SUDO systemctl is-active docker >/dev/null
  info "Docker 服务已启动"
}

add_user_to_docker_group() {
  log "配置 docker 用户组"

  if ! getent group docker >/dev/null 2>&1; then
    $SUDO groupadd docker
  fi

  if id -nG "${TARGET_USER}" | grep -qw docker; then
    info "${TARGET_USER} 已在 docker 组中"
  else
    $SUDO usermod -aG docker "${TARGET_USER}"
    warn "已将 ${TARGET_USER} 加入 docker 组。需要退出 SSH 并重新登录后，才能免 sudo 使用 docker。"
  fi
}

verify_installation() {
  log "验证 Docker 安装"

  $SUDO docker version
  $SUDO docker compose version

  log "测试 hello-world 镜像"
  if $SUDO docker run --rm hello-world; then
    info "Docker hello-world 测试成功"
  else
    warn "Docker 已安装，但 hello-world 拉取或运行失败。常见原因是 Docker Hub 网络/DNS/代理问题。"
    warn "可以稍后配置 registry mirror，或在网络正常后重试: sudo docker run --rm hello-world"
  fi
}

main() {
  require_cmd dpkg
  require_cmd fuser

  check_system
  wait_for_apt_lock
  install_prerequisites
  add_docker_repo
  install_docker
  enable_docker
  add_user_to_docker_group
  verify_installation

  log "安装完成"
  echo "当前用户: ${TARGET_USER}"
  echo
  echo "如果你希望免 sudo 使用 docker，请退出 SSH 后重新登录，然后执行："
  echo "  docker version"
  echo "  docker compose version"
}

main "$@"
