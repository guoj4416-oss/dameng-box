# 大梦软件盒 (DamengBox)

你的私人 **iOS 离线工具与横屏游戏盒子**。只占 **1 个免费 Apple ID 名额**，以后添加新工具或新游戏**无需重新编译、无需重装 App、无需购买 `.p12` 证书**。

## 内置功能

1. **导入 `.zip` 小程序 / 小游戏**：点右上角 `+`，直接导入包含 `index.html` 与可选 `manifest.json` 的 `.zip` 包。
2. **原生横竖屏切换 + 全屏沉浸**：在 `manifest.json` 中设置 `"orientation": "landscape"` 即可让游戏自动旋转至横屏全屏，退出时自动恢复竖屏。
3. **内置原生桥接 (`window.DamengBox`)**：
   - `saveVideoToPhotos(url)` — 下载视频并写入系统相册
   - `saveImageToPhotos(src)` — 保存网络图片或 Base64 图片到相册
   - `getClipboard()` / `copyText(text)` — 读写系统剪贴板
   - `httpRequest({ url, method, headers, body })` — 原生请求（绕开网页 CORS 限制）
   - `setOrientation("landscape" | "portrait" | "auto")` — 动态切换方向
   - `toast(message)` / `close()` — 原生轻提示 / 返回首页
4. **内置 2 个示例**：
   - `🎬 视频去水印`（支持剪贴板自动读取、视频预览、原生保存到相册）
   - `🎮 横屏闪避`（横屏全屏 60fps Canvas 游戏）

## `manifest.json` 模板

```json
{
  "id": "my-game",
  "name": "我的横屏游戏",
  "icon": "🎮",
  "version": "1.0.0",
  "orientation": "landscape",
  "fullscreen": true,
  "category": "游戏",
  "entry": "index.html",
  "description": "一句话简介"
}
```
