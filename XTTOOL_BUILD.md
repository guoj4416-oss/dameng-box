# 用 xtool 在 Windows（WSL）上本地编译大梦软件盒

> 目标：不依赖 GitHub Actions 的 `macos-15` 排队，在本地把同一份源码编译成 `DamengBox.app` 再打成 unsigned IPA。
> 现有 XcodeGen 工程（`project.yml` + `.github/workflows/build-ipa.yml`）保持不动，本文件只是备选本地链路。

## 已为 xtool 做好的适配（本仓库已提交）

| 文件 | 作用 |
| --- | --- |
| `Package.swift` | SwiftPM manifest（tools 5.9）：target `DamengBox`、依赖 ZIPFoundation、`BuiltInApps` 作为 SwiftPM resources 打包、排除 `Info.plist` 与 `Assets.xcassets` |
| `xtool.yml` | `bundleID: com.dameng.box`、`infoPath: Support/Info-xtool.plist`、`iconPath` 指向 `AppIcon-1024.png` |
| `Support/Info-xtool.plist` | xtool 增量 Info.plist（权限文案 / 横竖屏 / ATS / 文件共享，无 `$(...)` 占位符） |
| `DamengBox/Services/MiniAppStore.swift` | 用 `#if SWIFT_PACKAGE` 在 `Bundle.main` 找不到 `BuiltInApps` 时回退到 `Bundle.module`（Xcode 构建路径不受影响） |

## 一键脚本（WSL Ubuntu 里运行）

```bash
cd /mnt/c/Users/92768/.gemini/antigravity/scratch/dameng-box
bash scripts/xtool-setup.sh   # 装 Swift 6.4（Swiftly）+ 下载 xtool，并打印下一步提示
# 中途需要你本人：浏览器下载 Xcode.xip → xtool setup（Apple ID 登录 + 指定 xip 路径）
bash scripts/xtool-build.sh   # 编译 → 校验 Info.plist → 生成 dist/DamengBox-unsigned.ipa
```

> 若 WorkBuddy 的命令安全策略把 `wsl.exe` 列入程序黑名单，需要到 WorkBuddy 安全中心 → Command Security → Program Blacklist 中移除 `wsl.exe` 才能由 AI 代跑；否则你直接在 Ubuntu 终端执行上面命令即可。

## 一次性环境准备（Windows + WSL2）

1. **装 WSL2 + Ubuntu**（管理员 PowerShell）：`wsl --install`，然后重启。
2. **装 Swift 6.4 for Linux**：按 <https://swift.org/install/linux> 安装，`swift --version` 应显示 `Swift version 6.4`。
3. **（可选）只出 IPA 不需要**：`sudo apt-get install usbmuxd libimobiledevice-utils` 以及 USBIPD，只有想用 `xtool install` 直接连真机才需要。
4. **下载 `Xcode.xip`**：浏览器登录 <https://developer.apple.com/download/all/?q=Xcode> 下载 **Xcode 27.1**（Apple ID 登录并接受协议；文件 10GB 级别，公司网络慢的话这步耗时可能比排队还久）。

## 安装 xtool

在 Ubuntu（WSL）里：

```bash
curl -fL "https://github.com/xtool-org/xtool/releases/latest/download/xtool-$(uname -m).AppImage" -o xtool
chmod +x xtool
sudo mv xtool /usr/local/bin/
xtool --help
```

## 初始化（只需一次）

```bash
xtool setup
```

- 登录方式：免费 Apple ID 选 `1: Password`（邮箱 + 密码 + 2FA；凭据只发往 Apple）；有付费开发者账号可选 `0: API Key`。
- 随后按提示输入 `Xcode.xip` 的路径（例如 `/mnt/c/Users/92768/Downloads/Xcode.xip`），等待它提取并安装 Darwin Swift SDK。
- 验证：`swift sdk list` 输出 `darwin`。

## 构建与打包

```bash
# 进入项目（WSL 路径示例）
cd /mnt/c/Users/92768/.gemini/antigravity/scratch/dameng-box

# 编译（不联真机）
xtool dev build
# 产物：./xtool/DamengBox.app

# 打成未签名 IPA（与 Actions 产物结构一致）
mkdir -p dist/Payload
rm -rf dist/Payload/DamengBox.app
cp -R xtool/DamengBox.app dist/Payload/
(cd dist && rm -f DamengBox-unsigned.ipa && zip -r -9 DamengBox-unsigned.ipa Payload)
```

把 `dist/DamengBox-unsigned.ipa` 拖进 Windows 的 **Sideloadly**，用**同一 Apple ID 覆盖安装**（不要卸载旧版）即可保留全部小程序和数据。

## 重要注意

- **不要用 `xtool install` / `xtool dev` 直接装真机更新本 App**：免费账号签名时 xtool 会给 Bundle ID 加 `XTL-xxxx.` 前缀，可能被系统当成另一个 App 导致桌面数据看不到。只取它编出来的 `.app`/IPA，再由 Sideloadly 签名安装。
- 若 `xtool dev build` 生成的 `.app` 里 `Info.plist` 的 `CFBundleIdentifier` 不是 `com.dameng.box`（xtool 在构建/签名的某些阶段可能改写），请打 IPA 前检查：`/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' xtool/DamengBox.app/Info.plist`，或 `defaults read ...`。
- 建议提交 `Package.resolved`（首次构建生成）锁定 ZIPFoundation 版本。
- xtool 依赖 Apple 私有协议（`xtool auth` 免费账号走 password 模式），Apple 改协议时可能需升级 xtool；GitHub Actions 云端 `macos-15` 仍是稳定主路径。
- 2.0 beta 支持直接编 `.xcodeproj`，目前仍走本 SwiftPM + `xtool.yml` 路线更稳。
