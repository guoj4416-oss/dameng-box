#!/usr/bin/env bash
# 用 xtool 在本地（WSL/Linux）编译大梦软件盒并打包成未签名 IPA
# 用前先确认：已运行 scripts/xtool-setup.sh 且 swift sdk list 含 darwin
# 用法： bash scripts/xtool-build.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

export PATH="$HOME/.local/bin:$HOME/.local/share/swiftly/bin:$PATH"
if ! command -v xtool >/dev/null 2>&1; then
  echo "未找到 xtool，请先运行 scripts/xtool-setup.sh" >&2
  exit 1
fi

if ! swift sdk list 2>/dev/null | grep -qi darwin; then
  echo "未找到 Darwin Swift SDK，请先运行 xtool setup 并按提示登录/指定 Xcode.xip" >&2
  exit 1
fi

echo "== xtool dev build =="
xtool dev build

APP="$ROOT/xtool/DamengBox.app"
if [ ! -d "$APP" ]; then
  echo "未找到产物 $APP（请确认项目根目录和 Package.swift 存在）" >&2
  exit 1
fi

echo "== 检查产物 Info.plist =="
python3 - "$APP/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    info = plistlib.load(f)
for k in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion", "MinimumOSVersion"):
    print(f"  {k}: {info.get(k)}")
if info.get("CFBundleIdentifier") != "com.dameng.box":
    print("警告: CFBundleIdentifier 不是 com.dameng.box！请检查 xtool.yml 的 bundleID。")
PY

echo "== 打包未签名 IPA =="
mkdir -p "$ROOT/dist/Payload"
rm -rf "$ROOT/dist/Payload/DamengBox.app"
cp -R "$APP" "$ROOT/dist/Payload/"
(cd "$ROOT/dist" && rm -f DamengBox-unsigned.ipa && zip -r -9 -q DamengBox-unsigned.ipa Payload)
cp -f "$ROOT/dist/DamengBox-unsigned.ipa" "$ROOT/DamengBox-unsigned-v1.4.0.ipa" 2>/dev/null || true
ls -lh "$ROOT/dist/DamengBox-unsigned.ipa"
echo "完成：$ROOT/dist/DamengBox-unsigned.ipa"
echo "下一步：拖进 Windows 的 Sideloadly，用同一个 Apple ID 覆盖安装（不要卸载旧版）。"
