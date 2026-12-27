# 大梦商店网站 / 目录规范 + 给网站开发 AI 的提示词

> 大梦软件盒 v1.5.0 起内置「大梦商店」：盒子读取网站上的一份 `catalog.json`，按应用 `id` + 版本号判断**未安装（可安装）/ 已安装最新 / 可更新 / 本地较新**，点一下即可下载 zip 并安装或覆盖更新（保留本地数据）。
> 本文件包含：① 给网站开发 AI 的直接可复制提示词；② `catalog.json` 字段规范与示例；③ 发版流程。

---

## 一、直接复制给「做网站」的 AI 的提示词

```text
你负责为「大梦软件盒（DamengBox）v1.5.0」制作一个静态网站（托管在 WorkBuddy 的网站托管上），作为盒子内「大梦商店」的货源站与展示页。

一、网站要做两件事
1. 给人看：手机友好的展示页，卡片列表展示每个小游戏/小程序（Emoji 图标、名称、版本、分类、简介、更新日期、下载 zip 按钮）；顶部说明「在大梦软件盒 → 右上角购物袋图标 → 大梦商店 → 粘贴商店地址即可安装/更新」，并提供「复制商店地址」按钮，地址就是 https://<你的域名>/catalog.json。
2. 给盒子读：站点根目录提供 catalog.json（格式见下），每个小程序提供可下载的 .zip。

二、catalog.json 规范（必须严格遵守）
- 路径：站点根目录 /catalog.json；Content-Type: application/json；不要登录、不要跳转到 HTML，必须能直接 GET 到纯 JSON。
- 结构（对象优先；顶层数组也兼容，但请用对象）：
{
  "schema": 1,
  "updatedAt": "2026-12-27T00:00:00Z",
  "apps": [
    {
      "id": "my-game",
      "name": "我的横屏游戏",
      "icon": "🎮",
      "version": "1.2.0",
      "versionCode": 3,
      "description": "一句话简介",
      "category": "游戏",
      "orientation": "landscape",
      "fullscreen": true,
      "showCloseButton": false,
      "zipUrl": "apps/my-game-1.2.0.zip",
      "sha256": "可选，zip 的 SHA-256 小写十六进制",
      "size": 123456,
      "updatedAt": "2026-12-27"
    }
  ]
}
- 字段说明：
  - id：必填，主键，只能用字母/数字/-/_（盒子会转小写）。必须与 zip 内 manifest.json 的 id 完全一致；更新版本时 id 绝不能改。
  - name：显示名称；icon：Emoji（备选）；version：显示用版本号（如 1.2.0）；versionCode：必填整数，每次发版 +1（盒子优先用它判断是否有更新，避免 1.10 与 1.9 字符串比较出错）。
  - description、category、orientation（portrait/landscape/auto）、fullscreen、showCloseButton：可选展示/元数据，实际以 zip 内 manifest.json 为准。
  - zipUrl：必填，可填相对路径（如 apps/my-game-1.2.0.zip，相对 catalog.json 所在目录解析）或绝对 https 地址。
  - sha256、size、updatedAt：可选，填了盒子会在下载后校验 sha256。
- 更新检测逻辑（盒子端）：已装且 versionCode（没有则比较 version 数字段）大于本地 → 可更新；相等 → 最新；小于 → 本地较新不降级；未装 → 可安装。

三、zip 包与文件布局（必须）
- 每个小程序一个 zip：解压后根目录（或唯一子文件夹内）必须直接包含 index.html 与 manifest.json（与「直接 .zip 导入盒子」的包完全相同，规范见 MINIAPP_DEV_GUIDE.md）。
- manifest.json 必须包含 id、name、version、versionCode，且 id 与 catalog 一致，version/versionCode 与该版本一致。
- 建议目录：
  /index.html               展示页
  /catalog.json
  /apps/<id>-<version>.zip  包（文件名带版本号防止缓存）
  /icons/...                可选（当前展示用 Emoji 即可）
- 发版：上传/替换新 zip（文件名换新版本号）→ 修改 catalog.json 对应条目的 version、versionCode(+1)、zipUrl、sha256、size、updatedAt → 网站部署。不要删除旧版本 zip 文件名引用前请同步更新 catalog。
- 可选：再写一个小脚本 scan-apps.py（或 Node），扫描 /apps/*.zip 自动生成 catalog.json（读每个 zip 内 manifest.json，计算 sha256/size，versionCode 取 manifest 的 versionCode 或自动 +1），方便我以后每次只丢 zip 就跑一遍。脚本要说明 Windows 和 Linux 用法。

四、展示页要求
- 移动端优先、单页、无外部 CDN 依赖（内联 CSS/JS），Eye-catching 但简洁；列表展示应用；每个卡片有「下载 zip」链接（指向 catalog 里的 zipUrl）。
- 顶部固定说明区包含：站点标题「大梦商店」、复制 catalog 地址按钮（https://<域名>/catalog.json）、更新截止时间（catalog.updatedAt）。注意：页面里的域名请写成运行时用 location.origin 动态拼出真实地址，不要写死。
- 如果做在线预览 iframe，请在页面注明：浏览器里没有 window.DamengBox 原生能力，存相册/横屏等要进大梦软件盒里才完整。

五、交付要求
- 输出完整的静态站点文件（index.html、catalog.json、apps/ 下 zip、可选的生成脚本）。
- 给出部署后的站点根地址和 catalog.json 完整地址，以及以后发新版本的步骤说明。
- 自检：浏览器直接打开 /catalog.json 能看到 JSON；catalog 中每个 zipUrl 能下载到合法 zip；zip 内 manifest.json 的 id/version/versionCode 与 catalog 一致。
```

---

## 二、`catalog.json` 示例（两个应用）

```json
{
  "schema": 1,
  "updatedAt": "2026-12-27T02:00:00Z",
  "apps": [
    {
      "id": "my-game",
      "name": "我的横屏游戏",
      "icon": "🎮",
      "version": "1.2.0",
      "versionCode": 3,
      "description": "横屏闪避小游戏",
      "category": "游戏",
      "orientation": "landscape",
      "fullscreen": true,
      "showCloseButton": false,
      "zipUrl": "apps/my-game-1.2.0.zip",
      "size": 123456,
      "sha256": "在此填 zip 的小写 hex",
      "updatedAt": "2026-12-27"
    },
    {
      "id": "video-tool",
      "name": "视频工具箱",
      "icon": "🎬",
      "version": "2.0.0",
      "versionCode": 8,
      "description": "视频解析与下载",
      "category": "工具",
      "orientation": "portrait",
      "zipUrl": "apps/video-tool-2.0.0.zip"
    }
  ]
}
```

---

## 三、在盒子里怎么用

1. 安装新版大梦软件盒（v1.5.0+，`com.dameng.box`，覆盖安装不丢数据）。
2. 首页右上角 **购物袋图标** → 大梦商店。
3. 在「商店地址」填网站的 `catalog.json` 地址（例如 `https://你的站/` 或 `https://你的站/catalog.json`，盒子会自动补全），点「保存并刷新」。
4. 「可安装」→ 点「安装」；有新版后「可更新」→ 点「更新」或「全部更新」；首页会出现蓝字提示和红点角标。
5. 删除仍到首页「管理」里操作；删除后再去商店即可重新安装。
6. 盒子只在打开商店/启动时联网拉目录、点安装/更新时才下载 zip；小程序装好后照旧离线运行。

> 提示：商店默认不设地址，由用户自己在 App 里填；若希望后续版本内置默认商店地址，把域名发我即可写进外壳默认值。
