# 大梦软件盒（DamengBox）小程序 / 横屏游戏开发说明

将本文件直接发给任何 AI，告诉它：**“请严格按照这份规范开发并打包成 `.zip`”**，即可一键导入「大梦软件盒」运行。

---

## 一、大梦软件盒源码位置

- 本地工程目录：`C:\Users\92768\.gemini\antigravity\scratch\dameng-box`
- GitHub 仓库：https://github.com/guoj4416-oss/dameng-box
- 核心桥接源码：`DamengBox/Services/NativeBridge.swift`
- 小程序加载与导入逻辑：`DamengBox/Services/MiniAppStore.swift`
- 容器与横竖屏控制：`DamengBox/Views/MiniAppContainerView.swift`
- 内置示例：`DamengBox/BuiltInApps/`

---

## 二、`.zip` 小程序包结构

```text
my-app.zip
├── manifest.json       # 小程序配置（推荐填写）
├── index.html          # 入口文件（必需）
├── app.js / style.css  # 其他静态资源（可选，使用相对路径）
└── assets/...          # 图片、音频等（可选）
```

> 打包时既可以直接压缩这几个文件，也可以把它们放在单个文件夹里再压缩；盒子会自动识别根目录。

---

## 三、`manifest.json` 字段规范

```json
{
  "id": "my-app-id",
  "name": "应用显示名称",
  "icon": "🎬",
  "version": "1.0.0",
  "orientation": "portrait",
  "fullscreen": false,
  "showCloseButton": false,
  "category": "工具",
  "entry": "index.html",
  "description": "一句话简介"
}
```

| 字段 | 类型 | 必填 | 说明 |
| :--- | :--- | :--- | :--- |
| `id` | string | 推荐 | 唯一标识（仅字母/数字/`-`/`_`，导入同 `id` 会覆盖更新） |
| `name` | string | 推荐 | 首页宫格显示名称 |
| `icon` | string | 可选 | Emoji 图标（如 `🎬`、`🎮`、`🧰`） |
| `version` | string | 可选 | 版本号，默认 `"1.0.0"` |
| `orientation` | string | 可选 | `"portrait"`（竖屏，默认）/ `"landscape"`（横屏）/ `"auto"`（自适应） |
| `fullscreen` | boolean | 可选 | `true` 隐藏状态栏与安全区留白（横屏游戏默认 `true`） |
| `showCloseButton` | boolean | 可选 | `false` 隐藏右上角系统悬浮 `✕` 按钮（默认 `true`）。隐藏后可由小程序页面自定义“返回首页”按钮并调用 `window.DamengBox.close()`；用户随时可**三指轻点屏幕**呼出安全返回菜单 |
| `category` | string | 可选 | 分类（如 `"工具"`、`"游戏"`），用于搜索 |
| `entry` | string | 可选 | 入口 HTML 文件名，默认 `"index.html"` |
| `description` | string | 可选 | 一句话简介 |

---

## 四、原生 JS 桥接接口（`window.DamengBox`）

> **重要**：所有原生接口都在网页脚本执行前通过 `.atDocumentStart` 注入到 **`window.DamengBox`**（**区分大小写**），且全部返回 **Promise**。
> 原生 `WKScriptMessageHandler` 通道名为 `DamengBoxBridge`。

### 1. 判断是否运行在大梦软件盒内

```js
const inBox = Boolean(window.DamengBox && window.DamengBox.isNativeBox);
```

### 2. 读取剪贴板：`getClipboard()`

```js
const text = await window.DamengBox.getClipboard(); // 返回 string
```

### 3. 写入剪贴板：`copyText(text)`

```js
await window.DamengBox.copyText("要复制的内容"); // 返回 true
```

### 4. 原生 HTTP 请求（绕开网页 CORS 跨域限制）：`httpRequest(options)`

```js
const res = await window.DamengBox.httpRequest({
  url: "https://example.com/api/parse",
  method: "POST",                    // 默认 "GET"
  headers: { "Content-Type": "application/json" },
  body: { url: "https://..." }       // 可传对象或字符串
});
// 返回: { status: 200, body: "响应文本字符串" }
```

### 5. 下载视频并保存到 iPhone 系统相册：`saveVideoToPhotos(input)`

```js
// 方式 1：直接传字符串 url
await window.DamengBox.saveVideoToPhotos("https://example.com/video.mp4");

// 方式 2（v1.1.0+）：传对象支持 Referer / User-Agent / 自定义 headers（适合抖音等平台）
await window.DamengBox.saveVideoToPhotos({
  url: "https://example.com/video.mp4",
  referer: "https://www.douyin.com/",
  userAgent: "Mozilla/5.0 ...",
  headers: { "Cookie": "..." }
});
// 成功返回: { saved: true }
// 失败抛出 Error（如未授权相册、HTTP 错误、写入失败）
```

### 6. 保存图片到 iPhone 系统相册：`saveImageToPhotos(input)`

```js
// 支持网络 URL、data:image/...;base64,...，或对象 { source, url, headers }
await window.DamengBox.saveImageToPhotos("https://example.com/pic.jpg");
// 成功返回: { saved: true }
```

### 7. 其他新增接口（v1.1.0+）

```js
window.DamengBox.supports("saveVideoToPhotos"); // boolean
const device = await window.DamengBox.getDeviceInfo(); // { platform, systemVersion, model, boxVersion }
// 原生支持 alert() / confirm() / prompt() 弹窗
```

### 7. 动态切换屏幕方向：`setOrientation(mode)`

```js
await window.DamengBox.setOrientation("landscape"); // "portrait" | "landscape" | "auto"
```

### 8. 原生底部轻提示：`toast(message)`

```js
await window.DamengBox.toast("已保存到系统相册");
```

### 9. 隐藏/显示系统右上角返回大叉 & 自定义返回首页（v1.2.0+）

```js
// 动态隐藏或显示右上角悬浮 X 按钮
await window.DamengBox.setCloseButtonVisible(false);
await window.DamengBox.setCloseButtonVisible(true);

// 在你页面自己的“返回首页”按钮点击事件里调用：
await window.DamengBox.close();
```
> 注：隐藏大叉后，用户随时可以通过 **三指轻点屏幕任意位置** 呼出系统安全菜单（选择「返回首页」或「显示右上角关闭按钮」），不用担心误触或卡死。

### 10. 关闭当前小程序并返回首页：`close()`

```js
await window.DamengBox.close();
```

---

## 五、常见问题排查（如 `saveVideoToPhotos` 报错）

1. **接口对象名必须严格写成 `window.DamengBox`**（注意大小写 `D` 和 `B`）。
2. **`saveVideoToPhotos` 当前只接收字符串参数 `url`**，不能传对象 `{ url, headers }`。
3. 视频预览推荐直接用：
   ```html
   <video controls playsinline webkit-playsinline src="..."></video>
   ```
4. 本盒子支持：HTML5、CSS3、JS、Canvas 2D、WebGL、WebAssembly、Web Audio、`localStorage`；**不支持**直接运行 `.ipa`。
5. 若遇到抖音等平台下载视频需要携带特定 `Referer` / `User-Agent` / `Cookie` 才能下载成功，需在原生 `NativeBridge.swift` 扩展 `saveVideoToPhotos` 支持自定义 `headers` 参数后再重新编译。
