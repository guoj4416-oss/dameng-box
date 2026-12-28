# 大梦软件盒（DamengBox）小程序 / 横屏游戏开发说明 v1.7.0

将本文件直接发给任何 AI，告诉它：**「请严格按照这份规范开发并打包成 `.zip`」**，即可一键导入「大梦软件盒」运行。

---

## 一、项目信息

- **外壳源码仓库**：https://github.com/guoj4416-oss/dameng-box（分支 `main`，工作流 `build-ipa.yml`，`macos-15`）
- **本地工程目录**：`C:\Users\92768\.gemini\antigravity\scratch\dameng-box`（资料副本：`D:\大梦软件库\大梦工具盒\source`）
- **桥接实现**：`DamengBox/Services/NativeBridge.swift`
- **加载与导入**：`DamengBox/Services/MiniAppStore.swift`
- **容器与方向控制**：`DamengBox/Views/MiniAppContainerView.swift`
- **当前外壳版本**：`v1.7.0`（Build `10`），Bundle ID 固定 `com.dameng.box`

> **v1.3.0 起平台级网络加速对所有小程序自动生效，无需逐个定制**：连接复用与更大 HTTP 缓存、常见平台智能 `Referer/UA`、大文件 HEAD 探测 + `Range` 分片并发下载、下载结果本地缓存、`saveVideoToPhotos` 命中缓存免二次下载、按小程序 ID 的 WKWebView 热复用。老小程序零改动即可受益。

---

## 二、`.zip` 小程序包结构

```text
my-app.zip
├── manifest.json       # 小程序配置（推荐填写）
├── index.html          # 入口文件（必需）
├── app.js / style.css  # 其他静态资源（可选，使用相对路径）
└── assets/...          # 图片、音频等（可选）
```

> 既可以直接压缩这几个文件，也可以放在单个文件夹里再压缩；盒子会自动识别根目录。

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
  "showCloseButton": true,
  "category": "工具",
  "entry": "index.html",
  "description": "一句话简介",
  "defaultHeaders": {
    "Referer": "https://example.com/"
  }
}
```

| 字段 | 类型 | 必填 | 说明 |
| :--- | :--- | :--- | :--- |
| `id` | string | 推荐 | 唯一标识（仅字母/数字/`-`/`_`，同 ID 导入会弹窗选覆盖或保留两个） |
| `name` | string | 推荐 | 首页宫格显示名称 |
| `icon` | string | 可选 | Emoji 图标（如 `🎬`、`🎮`、`🧰`）；当 `iconFile` 有效时作为旧外壳回退 |
| `iconFile` | string | 可选 | v1.4.0+，小程序包内自定义图片图标文件名（如 `icon.png`，支持 png/jpg/jpeg/webp），优先于 `icon` 显示在首页宫格 |
| `version` | string | 可选 | 版本号，默认 `"1.0.0"` |
| `versionCode` | int | 可选 | v1.5.0+，整数版本号（每发一版 +1）；大梦商店更新比对优先用它，避免 `1.10.0` 与 `1.9.0` 字符串比较出错 |
| `orientation` | string | 可选 | `"portrait"`（竖屏，默认）/ `"landscape"`（横屏）/ `"auto"`（自适应） |
| `fullscreen` | boolean | 可选 | `true` 隐藏状态栏与安全区留白（横屏游戏默认 `true`） |
| `showCloseButton` | boolean | 可选 | `false` 隐藏右上角系统悬浮 `✕` 按钮（默认 `true`）；隐藏后页面需自定义返回按钮调用 `window.DamengBox.close()`；用户随时可**三指轻点屏幕**呼出安全返回菜单 |
| `category` | string | 可选 | 分类（如 `"工具"`、`"游戏"`），用于搜索 |
| `entry` | string | 可选 | 入口 HTML 文件名，默认 `"index.html"` |
| `description` | string | 可选 | 一句话简介 |
| `defaultHeaders` | object | 可选 | v1.3.0+，小程序级默认 HTTP 请求头，原生请求自动注入，可被单次调用参数覆盖 |

---

## 四、原生 JS 桥接接口（`window.DamengBox`）

> **重要**：所有原生接口在网页脚本执行前通过 `.atDocumentStart` 注入到 **`window.DamengBox`**（**区分大小写**），除 `supports` 外全部返回 **Promise**。原生消息通道名为 `DamengBoxBridge`。

### 1. 判断是否运行在大梦软件盒内 / 能力检测

```js
const inBox = Boolean(window.DamengBox && window.DamengBox.isNativeBox);
if (window.DamengBox.supports('downloadFile')) {
  // 使用 v1.3.0 新能力
}
```

### 2. 剪贴板

```js
const text = await window.DamengBox.getClipboard();
await window.DamengBox.copyText("要复制的内容");
```

### 3. 原生 HTTP 请求（绕开 CORS）

```js
// 传统用法（返回 body 字符串，兼容所有版本）
const res = await window.DamengBox.httpRequest({
  url: "https://example.com/api/parse",
  method: "POST",                    // 默认 "GET"
  headers: { "Content-Type": "application/json" },
  body: { url: "https://..." },       // 对象或字符串
  timeout: 30
});
// { status: 200, body: "响应文本", headers: {...}, finalUrl: "..." }

// v1.3.0+ 推荐：JSON 接口直接拿对象，省去页面 JSON.parse；GET 可设内存缓存秒数
const res = await window.DamengBox.httpRequest({
  url: "https://example.com/api/config",
  responseType: "json",
  cacheTTL: 300
});
// { status: 200, json: {...}, headers: {...}, finalUrl: "..." }
```

### 4. 通用下载（v1.3.0+，推荐所有下载类小程序使用）

```js
const file = await window.DamengBox.downloadFile({
  url: "https://example.com/video.mp4",
  referer: "https://www.douyin.com/",     // 可选，留空时外壳自动按域名推断
  userAgent: "Mozilla/5.0 ...",           // 可选
  headers: { "Cookie": "..." },           // 可选
  cacheKey: "video-123",                  // 可选，用于命中缓存
  fileName: "video.mp4"                   // 可选，指定扩展名
});
// 返回: { filePath: "/var/.../.cache/xxx.mp4", localUrl: "file:///var/...", cached: false, size: 123456 }
```

外壳自动执行：HEAD 探测 → 支持 `Range` 且大于 512KB 时 3~5 分片并发 → 落盘到小程序私有 `.cache/` 目录（自动排除 iCloud 备份）→ 再次请求相同 URL 直接命中缓存。

### 5. 下载进度与缓存清理（v1.3.0+）

```js
await window.DamengBox.onDownloadProgress(({ id, received, total }) => {
  if (total > 0) console.log(`进度 ${Math.round(received / total * 100)}%`);
});
await window.DamengBox.clearCache(); // 清空当前小程序的下载与 GET 缓存
```

### 6. 视频 / 图片保存到系统相册

```js
// 方式 1：直接传 URL（v1.3.0 起自动走通用下载引擎，且命中缓存时零流量）
await window.DamengBox.saveVideoToPhotos("https://example.com/video.mp4");

// 方式 2：传对象，支持自定义头或本地文件路径（v1.3.0+）
await window.DamengBox.saveVideoToPhotos({
  url: "https://example.com/video.mp4",
  referer: "https://www.douyin.com/",
  userAgent: "Mozilla/5.0 ...",
  headers: { "Cookie": "..." }
});
await window.DamengBox.saveVideoToPhotos({ filePath: file.filePath }); // 复用已下载文件，零二次下载
// 成功返回: { saved: true }；失败抛出 Error

// 图片：网络 URL、data:image/...;base64,...，或 { source, url, headers }
await window.DamengBox.saveImageToPhotos("https://example.com/pic.jpg");
```

### 7. 屏幕方向与返回控制

```js
await window.DamengBox.setOrientation("landscape"); // "portrait" | "landscape" | "auto"
await window.DamengBox.setCloseButtonVisible(false);
await window.DamengBox.setCloseButtonVisible(true);
await window.DamengBox.close();
```
> 隐藏大叉后，用户随时可通过**三指轻点屏幕任意位置**呼出系统安全菜单（返回首页 / 显示右上角关闭按钮）。

### 8. 其他

```js
const device = await window.DamengBox.getDeviceInfo(); // { platform, systemVersion, model, boxVersion }
await window.DamengBox.toast("已保存到系统相册");
// 原生支持 alert() / confirm() / prompt()
```

### 9. 原生持久存储：`window.DamengBox.storage`（v1.6.0+）

```js
const canNative = window.DamengBox.supports('storage'); // boolean
await window.DamengBox.storage.set("bestScore", 120);                 // value 可为对象/数组/字符串/数字/布尔/null
const v = await window.DamengBox.storage.get("bestScore");            // 不存在返回 null
await window.DamengBox.storage.remove("bestScore");
const keys = await window.DamengBox.storage.keys();                   // string[]
await window.DamengBox.storage.clear();                               // 清空当前小程序全部原生存储
```

- 每个小程序独立存储，位置由外壳管理（`Documents/MiniAppData/<id>/storage.json`），不依赖 `file://` 浏览器源，**不占 `localStorage` 的 5MB 配额**。
- 更新小程序（商店覆盖同 id）不会清掉原生存储；随盒子「本地备份（完整/仅数据）」一起打包恢复。
- **数据保存规范（必须）**：需要长期保留的分数/进度/设置/解锁等全部用 `storage`（没有则回退带前缀 `localStorage`）；图片/音频/视频/模型等大资源不要放 storage，放包内或用 `downloadFile` 缓存（`.cache` 不进备份）；不要用 IndexedDB / Service Worker / Cache Storage / cookie / sessionStorage 存长期数据。
- 回退封装（同时兼容 v1.6.0 之前的外壳与浏览器调试）：`supports('storage')` 为假时，用 `localStorage` 且 key 必须以 `dm.<小程序id>.` 开头。

```js
const appId = 'my-game';
const box = window.DamengBox;
const useNative = !!(box && box.supports && box.supports('storage'));
const prefix = 'dm.' + appId + '.';
async function loadData(key, fallback) {
  try {
    if (useNative) { const v = await box.storage.get(key); return v === null || v === undefined ? fallback : v; }
    const raw = localStorage.getItem(prefix + key);
    return raw == null ? fallback : JSON.parse(raw);
  } catch (e) { return fallback; }
}
async function saveData(key, value) {
  if (useNative) { await box.storage.set(key, value); return; }
  localStorage.setItem(prefix + key, JSON.stringify(value));
}
```

### 10. 桌面快捷方式（v1.6.0+）

外壳注册了 URL Scheme：`damengbox://open?id=<小程序id>`。配合系统「快捷指令」的「打开 URL」操作并「添加到主屏幕」，用户可为每个小程序生成独立桌面图标，点开直达该小程序（数据与盒子里共用）。

### 11. 打开外部网页：`openInSafari` / `openExternal`（v1.7.0+）

```js
// 1) 应用内 Safari（SFSafariViewController，全屏，与 Safari 共享 Cookie/登录态，如 Google 登录可用；点 Done 返回小程序）
try {
  const r = await window.DamengBox.openInSafari("https://accounts.google.com/");
  // r => { opened: true }
} catch (e) {
  // 非 http/https、缺少 host、或当前无法展示页面时 reject
}

// 2) 调起系统默认浏览器（离开盒子，用户需自行切回）
try {
  const r = await window.DamengBox.openExternal("https://example.com/");
  // r => { opened: true }
} catch (e) { /* reject */ }
```

- **仅允许 `http` / `https` 且 host 非空的地址**；`javascript:`、`file:`、`data:` 等会被拒绝（Promise reject）。
- `openInSafari(url)`：在盒子内以全屏 `SFSafariViewController` 打开，**共享 Safari 的 Cookie 与登录态**（需要登录第三方账号、走 OAuth 授权页时首选），关闭（Done）后回到小程序原页面与状态；成功 resolve `{ opened: true }`。
- `openExternal(url)`：调用 `UIApplication.shared.open` 交给系统浏览器/对应 App 打开，成功 resolve `{ opened: true }`，失败 reject。
- 老外壳（v1.7.0 之前）没有这两个方法：先 `window.DamengBox.supports('openInSafari')` 判断，没有时回退 `window.open(url, '_blank')` 或直接显示可复制链接。
- 建议：账号登录/授权页用 `openInSafari`（留在盒子内、登录态共享）；需要用户用系统浏览器或其它 App 完成的场景才用 `openExternal`。

---

## 五、给小程序开发 AI 的统一实现规范（必读）

所有新小程序必须按以下模板逻辑编写，保证在盒子里获得最佳速度，不针对单个软件特化：

1. **能力检测与降级**：凡 v1.3.0 新接口先用 `supports()` 判断；不可用时回退到旧接口，保证旧外壳也能跑。
2. **下载与预览一次完成**：视频类小程序先 `downloadFile(url, headers)` 落盘，再把返回的 `filePath` / `localUrl` 交给 `<video controls playsinline webkit-playsinline src="...">` 预览；点保存时调用 `saveVideoToPhotos({ filePath })`，**同一份文件既不二次联网也不二次下载**。
3. **请求头交给外壳**：通常不必手写 `Referer/UA`（外壳已内置抖音/快手/B站/小红书/微博等常见域名映射）；特殊平台才在调用时传 `referer / userAgent / headers`，或在 `manifest.json` 配 `defaultHeaders`。
4. **JSON 接口用 `responseType: "json"`**：避免页面再次 `JSON.parse`；对稳定的 GET 配置类接口加 `cacheTTL`（如 300 秒），减少重复往返。
5. **展示下载进度**：注册 `onDownloadProgress` 并显示百分比或进度条，避免长下载时像卡死。
6. **资源约定**：HTML/CSS/JS 使用相对路径；支持 HTML5、CSS3、JS、Canvas 2D、WebGL、WebAssembly、Web Audio、`localStorage`；**不支持**直接运行 `.ipa`。
7. **数据持久化（v1.6.0 起必读）**：需要保留的数据（分数、进度、设置、解锁状态）一律优先用 `window.DamengBox.storage`（`set/get/remove/keys/clear`）；无 `storage` 时回退 `localStorage` 且 key 必须以 `dm.<小程序id>.` 开头（避免多小程序共用 `file://` 源互相覆盖）；建议整块 JSON 存一条；单条数据 < 1MB；不要把图片/音视频等大资源写入存储（放包内或 `downloadFile` 缓存）；不要用 IndexedDB / Service Worker / cookie / sessionStorage 存长期数据。完整说明见上方「9. 原生持久存储」。
8. **外部网页（v1.7.0 起）**：需要登录第三方账号 / 走网页授权时用 `window.DamengBox.openInSafari(url)`（应用内全屏 Safari，共享 Safari Cookie）；需要交给系统浏览器才用 `openExternal(url)`；先用 `supports('openInSafari')` 检测并降级。只允许 http/https。

### 标准参考实现（视频/下载类小程序）

```js
const box = window.DamengBox;
if (box && box.supports('onDownloadProgress')) {
  await box.onDownloadProgress(({ received, total }) => {
    if (total > 0) setStatus(`下载中 ${Math.round(received / total * 100)}%`);
  });
}

async function fetchVideo(url, headers = {}) {
  if (box && box.supports('downloadFile')) {
    const f = await box.downloadFile({ url, ...headers });
    videoEl.src = f.localUrl || f.filePath;  // 本地预览，零二次联网
    return f.filePath;
  }
  videoEl.src = url; // 旧版本降级
  return null;
}

async function saveVideo(url, filePath, headers = {}) {
  if (box && filePath && box.supports('downloadFile')) {
    await box.saveVideoToPhotos({ filePath }); // 本地直写相册
  } else {
    await box.saveVideoToPhotos({ url, ...headers });
  }
}
```

---

## 六、常见问题排查

1. **接口对象名必须严格写成 `window.DamengBox`**（注意大小写 `D` 和 `B`）。
2. **`saveVideoToPhotos` 支持字符串 URL，也支持对象 `{ url, referer, userAgent, headers, filePath }`**；v1.3.0 起无需小程序自己处理 `Referer/UA` 也能自动适配常见平台。
3. 视频预览推荐 `<video controls playsinline webkit-playsinline src="..."></video>`；v1.3.0 起优先把 `downloadFile` 返回的 `localUrl` 赋给 `src`。
4. 若下载提示「请在系统设置中允许访问相册」，需开启相册写入权限；若提示「无效的本地文件路径」，说明传入了非当前小程序 `.cache/` 目录的 `filePath`。
5. 不同小程序之间 `localStorage` 相互隔离且随热复用保留；覆盖导入同 ID 小程序会自动清理旧缓存视图，加载新内容。
