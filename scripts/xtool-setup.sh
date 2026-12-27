#!/usr/bin/env bash
# 一键准备 xtool 本地编译环境（在 WSL2 Ubuntu 终端里、用普通用户运行，不要 sudo 整个脚本）
# 用法： bash scripts/xtool-setup.sh
set -euo pipefail
# 已安装 Swiftly 时先加载其环境，避免重复下载和重新 init
if [ -f "$HOME/.local/share/swiftly/env.sh" ]; then
  # shellcheck disable=SC1090
  . "$HOME/.local/share/swiftly/env.sh"
fi
export PATH="$HOME/.local/share/swiftly/bin:$HOME/.local/bin:$PATH"

echo "== 1/3 Swift 工具链 =="
if ! command -v swift >/dev/null 2>&1; then
  echo "未检测到 swift，正在通过 Swiftly 安装（需要联网）..."
  cd "$HOME"
  ARCH="$(uname -m)"
  curl -fL "https://download.swift.org/swiftly/linux/swiftly-${ARCH}.tar.gz" -o swiftly.tar.gz
  tar -zxf swiftly.tar.gz
  ./swiftly init --quiet-shell-followup || ./swiftly init
  # shellcheck disable=SC1090
  [ -f "$HOME/.local/share/swiftly/env.sh" ] && . "$HOME/.local/share/swiftly/env.sh"
  export PATH="$HOME/.local/share/swiftly/bin:$PATH"
  swiftly install --use 6.4 || swiftly install --use latest
  hash -r || true
fi
swift --version

echo
echo "== 2/3 xtool =="
mkdir -p "$HOME/.local/bin"
XT="$HOME/.local/bin/xtool"
if [ ! -x "$XT" ]; then
  echo "下载 xtool AppImage..."
  curl -fL "https://github.com/xtool-org/xtool/releases/latest/download/xtool-$(uname -m).AppImage" -o "$XT"
  chmod +x "$XT"
fi
"$XT" --help | head -5

echo
echo "== 3/3 还差一步（需你本人用 Apple ID 交互） =="
cat <<'EOT'
  a) 用浏览器登录 https://developer.apple.com/download/all/?q=Xcode
     下载 Xcode 27.1 的 Xcode.xip（10GB 级，需要 Apple ID 并同意协议）
     下载后建议从 Windows 复制到 WSL 家目录（例如 /mnt/c/Users/92768/Downloads/Xcode.xip 可直接用）
  b) 运行： xtool setup
     - 免费 Apple ID 选 1: Password（邮箱 + 密码 + 2FA；凭据只发给 Apple）
     - 有付费开发者账号选 0: API Key（App Manager Key）
     - 按提示填 Xcode.xip 路径，等待提取安装 Darwin Swift SDK
  c) 验证： swift sdk list  应出现 darwin
  d) 回到项目根目录运行： bash scripts/xtool-build.sh
EOT
