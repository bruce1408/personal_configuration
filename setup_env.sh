#!/usr/bin/env bash
set -euo pipefail

log() {
  echo
  echo "==== $* ===="
}

warn() {
  echo "[WARN] $*"
}

info() {
  echo "[INFO] $*"
}

if [ "${EUID}" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
  CURRENT_USER="${SUDO_USER}"
else
  CURRENT_USER="$(id -un)"
fi

USER_HOME="$(getent passwd "${CURRENT_USER}" | cut -d: -f6)"

if [ -z "${USER_HOME}" ] || [ ! -d "${USER_HOME}" ]; then
  echo "[ERROR] 无法识别用户 ${CURRENT_USER} 的 home 目录"
  exit 1
fi

ZSHRC_PATH="${USER_HOME}/.zshrc"
P10K_PATH="${USER_HOME}/.p10k.zsh"
TMUX_CONF_PATH="${USER_HOME}/.tmux.conf"
VIMRC_PATH="${USER_HOME}/.vimrc"
BASHRC_PATH="${USER_HOME}/.bashrc"

OHMYZSH_DIR="${USER_HOME}/.oh-my-zsh"
ZSH_CUSTOM_DIR="${OHMYZSH_DIR}/custom"
P10K_THEME_DIR="${ZSH_CUSTOM_DIR}/themes/powerlevel10k"
TMUX_PLUGIN_DIR="${USER_HOME}/.tmux/plugins/tpm"

CONFIG_REPO_DIR="${USER_HOME}/.personal_configuration"

CONFIG_REPO_GITHUB="https://github.com/bruce1408/personal_configuration.git"
CONFIG_REPO_GITEE="https://gitee.com/bruce1408/personal_configuration.git"

if [ "${EUID}" -ne 0 ]; then
  SUDO="sudo"
else
  SUDO=""
fi

run_as_target_user() {
  if [ "${EUID}" -eq 0 ]; then
    sudo -u "${CURRENT_USER}" env HOME="${USER_HOME}" USER="${CURRENT_USER}" LOGNAME="${CURRENT_USER}" "$@"
  else
    env HOME="${USER_HOME}" USER="${CURRENT_USER}" LOGNAME="${CURRENT_USER}" "$@"
  fi
}

backup_file() {
  local f="$1"
  if [ -f "$f" ]; then
    cp "$f" "${f}.bak.$(date +%Y%m%d%H%M%S)"
    chown "${CURRENT_USER}:${CURRENT_USER}" "${f}.bak."* 2>/dev/null || true
    info "已备份: $f"
  fi
}

ensure_dir() {
  mkdir -p "$1"
  chown "${CURRENT_USER}:${CURRENT_USER}" "$1" 2>/dev/null || true
}

install_base() {
  log "安装基础软件"

  local packages=()
  local pkg

  for pkg in zsh curl wget git vim tmux; do
    if dpkg -s "$pkg" >/dev/null 2>&1; then
      info "$pkg 已安装，跳过"
    else
      packages+=("$pkg")
    fi
  done

  if [ "${#packages[@]}" -eq 0 ]; then
    info "基础软件都已安装，跳过 apt 安装"
    return
  fi

  $SUDO apt-get update
  $SUDO apt-get install -y "${packages[@]}"
}

clone_with_fallback() {
  local github_url="$1"
  local gitee_url="$2"
  local target_dir="$3"
  local name="$4"

  if run_as_target_user git clone --depth=1 "${github_url}" "${target_dir}"; then
    info "${name} 安装成功（GitHub）"
    return
  fi

  warn "${name} GitHub clone 失败，尝试 Gitee 镜像"

  if run_as_target_user git clone --depth=1 "${gitee_url}" "${target_dir}"; then
    info "${name} 安装成功（Gitee）"
    return
  fi

  warn "${name} 安装失败，请检查网络"
  exit 1
}

install_ohmyzsh() {
  log "安装 oh-my-zsh"

  if [ -d "${OHMYZSH_DIR}" ]; then
    info "检测到 ${OHMYZSH_DIR} 已存在，跳过安装"
    return
  fi

  ensure_dir "${USER_HOME}"
  unset ZSH || true

  clone_with_fallback \
    "https://github.com/ohmyzsh/ohmyzsh.git" \
    "https://gitee.com/mirrors/oh-my-zsh.git" \
    "${OHMYZSH_DIR}" \
    "oh-my-zsh"
}

install_plugins() {
  log "安装 zsh 插件"

  ensure_dir "${ZSH_CUSTOM_DIR}/plugins"
  ensure_dir "${ZSH_CUSTOM_DIR}/themes"

  if [ -d "${ZSH_CUSTOM_DIR}/plugins/zsh-autosuggestions" ]; then
    info "zsh-autosuggestions 已安装，跳过"
  else
    clone_with_fallback \
      "https://github.com/zsh-users/zsh-autosuggestions.git" \
      "https://gitee.com/phpxxo/zsh-autosuggestions.git" \
      "${ZSH_CUSTOM_DIR}/plugins/zsh-autosuggestions" \
      "zsh-autosuggestions"
  fi

  if [ -d "${ZSH_CUSTOM_DIR}/plugins/zsh-syntax-highlighting" ]; then
    info "zsh-syntax-highlighting 已安装，跳过"
  else
    clone_with_fallback \
      "https://github.com/zsh-users/zsh-syntax-highlighting.git" \
      "https://gitee.com/zhijiantianya/zsh-syntax-highlighting.git" \
      "${ZSH_CUSTOM_DIR}/plugins/zsh-syntax-highlighting" \
      "zsh-syntax-highlighting"
  fi
}

install_powerlevel10k() {
  log "安装 powerlevel10k"

  ensure_dir "${ZSH_CUSTOM_DIR}/themes"

  if [ -d "${P10K_THEME_DIR}" ]; then
    info "powerlevel10k 已安装，跳过"
    return
  fi

  clone_with_fallback \
    "https://github.com/romkatv/powerlevel10k.git" \
    "https://gitee.com/romkatv/powerlevel10k.git" \
    "${P10K_THEME_DIR}" \
    "powerlevel10k"
}

install_tmux_tpm() {
  log "安装 tmux TPM"

  ensure_dir "${USER_HOME}/.tmux/plugins"

  if [ -d "${TMUX_PLUGIN_DIR}" ]; then
    info "tmux TPM 已安装，跳过"
    return
  fi

  clone_with_fallback \
    "https://github.com/tmux-plugins/tpm.git" \
    "https://gitee.com/mirrors/tpm.git" \
    "${TMUX_PLUGIN_DIR}" \
    "tmux TPM"
}

sync_config_repo() {
  log "同步配置仓库"

  if [ -d "${CONFIG_REPO_DIR}/.git" ]; then
    info "检测到配置仓库已存在，执行更新"
    if run_as_target_user git -C "${CONFIG_REPO_DIR}" pull --ff-only; then
      info "配置仓库更新成功"
      return
    fi

    warn "配置仓库 pull 失败，保留现有仓库继续使用"
    return
  fi

  clone_with_fallback \
    "${CONFIG_REPO_GITHUB}" \
    "${CONFIG_REPO_GITEE}" \
    "${CONFIG_REPO_DIR}" \
    "配置仓库"
}

replace_configs_from_repo() {
  log "替换配置文件"

  sync_config_repo

  for f in p10_cfg.txt tmux_cfg.txt vimrc.txt; do
    if [ ! -f "${CONFIG_REPO_DIR}/${f}" ]; then
      warn "未找到 ${CONFIG_REPO_DIR}/${f}"
      exit 1
    fi
  done

  backup_file "${P10K_PATH}"
  backup_file "${TMUX_CONF_PATH}"
  backup_file "${VIMRC_PATH}"

  cp "${CONFIG_REPO_DIR}/p10_cfg.txt" "${P10K_PATH}"
  cp "${CONFIG_REPO_DIR}/tmux_cfg.txt" "${TMUX_CONF_PATH}"
  cp "${CONFIG_REPO_DIR}/vimrc.txt" "${VIMRC_PATH}"

  chown "${CURRENT_USER}:${CURRENT_USER}" "${P10K_PATH}" "${TMUX_CONF_PATH}" "${VIMRC_PATH}" 2>/dev/null || true

  info "已更新 ${P10K_PATH}"
  info "已更新 ${TMUX_CONF_PATH}"
  info "已更新 ${VIMRC_PATH}"
}

ensure_line_in_file() {
  local file="$1"
  local line="$2"

  touch "$file"
  if ! grep -Fqx "$line" "$file"; then
    echo "$line" >> "$file"
  fi
}

update_zshrc() {
  log "更新 ~/.zshrc"

  touch "${ZSHRC_PATH}"
  backup_file "${ZSHRC_PATH}"

  if grep -q '^export ZSH=' "${ZSHRC_PATH}"; then
    sed -i 's|^export ZSH=.*|export ZSH="$HOME/.oh-my-zsh"|' "${ZSHRC_PATH}"
  else
    sed -i '1i export ZSH="$HOME/.oh-my-zsh"' "${ZSHRC_PATH}"
  fi

  if grep -q '^ZSH_THEME=' "${ZSHRC_PATH}"; then
    sed -i 's|^ZSH_THEME=.*|ZSH_THEME="powerlevel10k/powerlevel10k"|' "${ZSHRC_PATH}"
  else
    ensure_line_in_file "${ZSHRC_PATH}" 'ZSH_THEME="powerlevel10k/powerlevel10k"'
  fi

  if grep -q '^plugins=' "${ZSHRC_PATH}"; then
    sed -i 's|^plugins=.*|plugins=(git zsh-autosuggestions zsh-syntax-highlighting)|' "${ZSHRC_PATH}"
  else
    ensure_line_in_file "${ZSHRC_PATH}" 'plugins=(git zsh-autosuggestions zsh-syntax-highlighting)'
  fi

  if ! grep -q '^source \$ZSH/oh-my-zsh.sh' "${ZSHRC_PATH}" && ! grep -q '^source $ZSH/oh-my-zsh.sh' "${ZSHRC_PATH}"; then
    ensure_line_in_file "${ZSHRC_PATH}" 'source $ZSH/oh-my-zsh.sh'
  fi

  if ! grep -q '^\[\[ ! -f ~/.p10k.zsh \]\] || source ~/.p10k.zsh' "${ZSHRC_PATH}"; then
    ensure_line_in_file "${ZSHRC_PATH}" '[[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh'
  fi

  chown "${CURRENT_USER}:${CURRENT_USER}" "${ZSHRC_PATH}" 2>/dev/null || true
  info ".zshrc 修改完成"
}

set_default_shell() {
  log "设置默认 shell 为 zsh"

  local zsh_path
  zsh_path="$(command -v zsh || true)"

  if [ -z "${zsh_path}" ]; then
    warn "未找到 zsh，跳过 chsh"
    return
  fi

  if ! grep -q "^${zsh_path}$" /etc/shells 2>/dev/null; then
    echo "${zsh_path}" | $SUDO tee -a /etc/shells >/dev/null || true
  fi

  local current_shell
  current_shell="$(getent passwd "${CURRENT_USER}" | cut -d: -f7 || true)"

  if [ "${current_shell}" = "${zsh_path}" ]; then
    info "默认 shell 已经是 ${zsh_path}，跳过"
    return
  fi

  $SUDO chsh -s "${zsh_path}" "${CURRENT_USER}" || warn "chsh 未成功，容器环境或权限受限时这很常见"
}

ensure_bash_auto_jump() {
  log "配置 bash 自动跳转 zsh"

  touch "${BASHRC_PATH}"

  if grep -q 'AUTO_SWITCH_TO_ZSH' "${BASHRC_PATH}"; then
    info ".bashrc 已存在自动跳转配置，跳过"
    return
  fi

  cat >> "${BASHRC_PATH}" <<'EOF'

# AUTO_SWITCH_TO_ZSH
if command -v zsh >/dev/null 2>&1; then
  if [ -t 1 ] && [ -z "${ZSH_VERSION:-}" ]; then
    exec zsh
  fi
fi
EOF

  chown "${CURRENT_USER}:${CURRENT_USER}" "${BASHRC_PATH}" 2>/dev/null || true
  info "已追加自动跳转到 ${BASHRC_PATH}"
}

fix_ownership() {
  log "修复配置目录权限"

  chown -R "${CURRENT_USER}:${CURRENT_USER}" \
    "${OHMYZSH_DIR}" \
    "${CONFIG_REPO_DIR}" \
    "${USER_HOME}/.tmux" \
    "${ZSHRC_PATH}" \
    "${BASHRC_PATH}" \
    "${P10K_PATH}" \
    "${TMUX_CONF_PATH}" \
    "${VIMRC_PATH}" 2>/dev/null || true
}

check_tools() {
  log "检查安装结果"

  zsh --version || true
  tmux -V || true
  vim --version | head -n 1 || true

  echo "CURRENT_USER=${CURRENT_USER}"
  echo "USER_HOME=${USER_HOME}"
  echo "OHMYZSH_DIR=${OHMYZSH_DIR}"
  echo "CONFIG_REPO_DIR=${CONFIG_REPO_DIR}"
}

finish() {
  log "安装完成"

  echo "请执行："
  echo "  exec zsh"
  echo
  echo "如果是 SSH 登录，也可以退出后重新登录。"
  echo
  echo "tmux 如需立即重载配置："
  echo "  tmux source-file ~/.tmux.conf"
  echo
  echo "tmux 插件首次安装可在 tmux 中按："
  echo "  prefix + I"
}

main() {
  log "目标用户"
  echo "CURRENT_USER=${CURRENT_USER}"
  echo "USER_HOME=${USER_HOME}"

  install_base
  install_ohmyzsh
  install_plugins
  install_powerlevel10k
  install_tmux_tpm
  replace_configs_from_repo
  update_zshrc
  set_default_shell
  ensure_bash_auto_jump
  fix_ownership
  check_tools
  finish
}

main
