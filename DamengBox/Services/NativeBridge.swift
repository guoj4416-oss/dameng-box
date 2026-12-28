import Foundation
import WebKit
import UIKit
import Photos
import CryptoKit
import SafariServices

final class NativeBridge: NSObject, WKScriptMessageHandler {
    static let handlerName = "DamengBoxBridge"

    weak var webView: WKWebView?
    var cacheDirectory: URL?
    var appID: String?
    var defaultHeaders: [String: String] = [:]
    var onClose: (() -> Void)?
    var onToast: ((String) -> Void)?
    var onSetCloseButtonVisible: ((Bool) -> Void)?

    private let responseCacheLock = NSLock()
    private var responseCache: [String: (expires: Date, value: Any)] = [:]

    private static let defaultUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    /// Common CDN domains mapped to their expected Referer so media works without per-app customization.
    private static let headerPresets: [(domain: String, referer: String)] = [
        ("douyin.com", "https://www.douyin.com/"),
        ("iesdouyin.com", "https://www.douyin.com/"),
        ("kuaishou.com", "https://www.kuaishou.com/"),
        ("chenzhongtech.com", "https://www.kuaishou.com/"),
        ("bilibili.com", "https://www.bilibili.com/"),
        ("bilivideo.com", "https://www.bilibili.com/"),
        ("biliapi.net", "https://www.bilibili.com/"),
        ("xiaohongshu.com", "https://www.xiaohongshu.com/"),
        ("xhslink.com", "https://www.xiaohongshu.com/"),
        ("weibo.com", "https://weibo.com/"),
        ("sinaimg.cn", "https://weibo.com/"),
        ("qq.com", "https://v.qq.com/"),
        ("tiktok.com", "https://www.tiktok.com/"),
        ("youtube.com", "https://www.youtube.com/"),
        ("googlevideo.com", "https://www.youtube.com/"),
        ("twitter.com", "https://x.com/"),
        ("twimg.com", "https://x.com/"),
        ("zhihu.com", "https://www.zhihu.com/"),
        ("163.com", "https://www.163.com/")
    ]

    /// Shared tuned session: connection reuse, HTTP cache, higher per-host concurrency, gzip/br kept.
    private static let networkSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.httpMaximumConnectionsPerHost = 8
        cfg.urlCache = URLCache(
            memoryCapacity: 16 * 1024 * 1024,
            diskCapacity: 120 * 1024 * 1024,
            diskPath: "DamengBoxNetworkCache"
        )
        cfg.requestCachePolicy = .useProtocolCachePolicy
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 300
        cfg.waitsForConnectivity = true
        return URLSession(configuration: cfg)
    }()

    /// JavaScript injected before any page script runs so `window.DamengBox` is always ready.
    static let injectedScript: String = """
    (function () {
      if (window.DamengBox) return;
      const pending = {};
      let seq = 1;
      let progressHandler = null;

      function call(action, payload) {
        return new Promise((resolve, reject) => {
          const id = 'cb_' + (seq++) + '_' + Date.now();
          pending[id] = { resolve, reject };
          window.webkit.messageHandlers.DamengBoxBridge.postMessage({
            id,
            action,
            payload: payload || {}
          });
        });
      }

      window.__DamengBoxResolve = function (id, ok, data, error) {
        const p = pending[id];
        if (!p) return;
        delete pending[id];
        if (ok) p.resolve(data);
        else p.reject(new Error(error || '操作失败'));
      };

      window.__DamengBoxProgress = function (id, received, total) {
        if (typeof progressHandler === 'function') {
          try { progressHandler({ id, received, total }); } catch (e) {}
        }
      };

      const api = {
        version: '1.7.0',
        isNativeBox: true,
        supports: (name) => {
          if (name === 'storage') return !!(api.storage && typeof api.storage.get === 'function');
          return typeof api[name] === 'function';
        },
        getDeviceInfo: () => call('getDeviceInfo'),
        getClipboard: () => call('getClipboard'),
        copyText: (text) => call('copyText', { text: String(text || '') }),
        httpRequest: (options) => call('httpRequest', options || {}),
        storage: {
          get: (key) => call('storageGet', { key: String(key) }),
          set: (key, value) => call('storageSet', { key: String(key), value: (value === undefined ? null : value) }),
          remove: (key) => call('storageRemove', { key: String(key) }),
          keys: () => call('storageKeys'),
          clear: () => call('storageClear')
        },
        downloadFile: (input) => {
          const payload = (input && typeof input === 'object') ? input : { url: String(input || '') };
          return call('downloadFile', payload);
        },
        onDownloadProgress: (handler) => {
          progressHandler = typeof handler === 'function' ? handler : null;
          return Promise.resolve(true);
        },
        clearCache: () => call('clearCache'),
        saveVideoToPhotos: (input) => {
          if (input && typeof input === 'object') {
            return call('saveVideoToPhotos', input);
          }
          return call('saveVideoToPhotos', { url: String(input || '') });
        },
        saveImageToPhotos: (input) => {
          if (input && typeof input === 'object') {
            return call('saveImageToPhotos', input);
          }
          return call('saveImageToPhotos', { source: String(input || '') });
        },
        setOrientation: (mode) => call('setOrientation', { mode: String(mode || 'portrait') }),
        setCloseButtonVisible: (visible) => call('setCloseButtonVisible', { visible: Boolean(visible) }),
        toast: (message) => call('toast', { message: String(message || '') }),
        close: () => call('close'),
        openInSafari: (url) => call('openInSafari', { url: String(url || '') }),
        openExternal: (url) => call('openExternal', { url: String(url || '') })
      };

      window.DamengBox = api;
    })();
    """

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.handlerName,
              let body = message.body as? [String: Any],
              let id = body["id"] as? String,
              let action = body["action"] as? String else { return }

        let payload = body["payload"] as? [String: Any] ?? [:]

        switch action {
        case "getDeviceInfo":
            let device = UIDevice.current
            let info: [String: Any] = [
                "platform": "iOS",
                "systemVersion": device.systemVersion,
                "model": device.model,
                "boxVersion": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.7.0"
            ]
            resolve(id: id, ok: true, data: info)

        case "getClipboard":
            let text = UIPasteboard.general.string ?? ""
            resolve(id: id, ok: true, data: text)

        case "copyText":
            let text = payload["text"] as? String ?? ""
            UIPasteboard.general.string = text
            resolve(id: id, ok: true, data: true)

        case "setOrientation":
            let mode = payload["mode"] as? String ?? "portrait"
            AppDelegate.setOrientation(mode)
            resolve(id: id, ok: true, data: mode)

        case "toast":
            let msg = payload["message"] as? String ?? ""
            DispatchQueue.main.async { self.onToast?(msg) }
            resolve(id: id, ok: true, data: true)

        case "setCloseButtonVisible":
            let visible = payload["visible"] as? Bool ?? true
            DispatchQueue.main.async { self.onSetCloseButtonVisible?(visible) }
            resolve(id: id, ok: true, data: visible)

        case "close":
            DispatchQueue.main.async { self.onClose?() }
            resolve(id: id, ok: true, data: true)

        case "openInSafari":
            handleOpenInSafari(id: id, payload: payload)

        case "openExternal":
            handleOpenExternal(id: id, payload: payload)

        case "httpRequest":
            handleHttpRequest(id: id, payload: payload)

        case "storageGet":
            handleStorageGet(id: id, payload: payload)

        case "storageSet":
            handleStorageSet(id: id, payload: payload)

        case "storageRemove":
            handleStorageRemove(id: id, payload: payload)

        case "storageKeys":
            handleStorageKeys(id: id)

        case "storageClear":
            handleStorageClear(id: id)

        case "downloadFile":
            handleDownloadFile(id: id, payload: payload)

        case "clearCache":
            clearDownloadCache(id: id)

        case "saveVideoToPhotos":
            handleSaveVideo(id: id, payload: payload)

        case "saveImageToPhotos":
            handleSaveImage(id: id, payload: payload)

        default:
            resolve(id: id, ok: false, error: "未知接口: \(action)")
        }
    }

    // MARK: - Open URL (in-app Safari / system browser)

    /// Only allow http/https URLs with a non-empty host (rejects javascript:, file:, data:, etc.).
    private static func validatedWebURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else { return nil }
        return url
    }

    /// Top-most view controller on the key window, used to present SFSafariViewController.
    private func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first else {
            return nil
        }
        var top = window.rootViewController
        while true {
            if let presented = top?.presentedViewController {
                top = presented
            } else if let nav = top as? UINavigationController, let visible = nav.visibleViewController {
                top = visible
            } else if let tab = top as? UITabBarController, let selected = tab.selectedViewController {
                top = selected
            } else {
                break
            }
        }
        return top
    }

    /// Open an http/https URL in SFSafariViewController (full screen, shares Safari cookies / login, Done to dismiss).
    private func handleOpenInSafari(id: String, payload: [String: Any]) {
        let raw = payload["url"] as? String ?? ""
        guard let url = Self.validatedWebURL(raw) else {
            resolve(id: id, ok: false, error: "无效的链接（仅支持 http/https）")
            return
        }
        DispatchQueue.main.async {
            guard let presenter = self.topViewController(), presenter.view.window != nil else {
                self.resolve(id: id, ok: false, error: "无法打开页面：找不到当前视图")
                return
            }
            let config = SFSafariViewController.Configuration()
            config.entersReaderIfAvailable = false
            let safari = SFSafariViewController(url: url, configuration: config)
            safari.dismissButtonStyle = .done
            safari.modalPresentationStyle = .fullScreen
            presenter.present(safari, animated: true) {
                self.resolve(id: id, ok: true, data: ["opened": true])
            }
        }
    }

    /// Open an http/https URL in the system browser via UIApplication.open.
    private func handleOpenExternal(id: String, payload: [String: Any]) {
        let raw = payload["url"] as? String ?? ""
        guard let url = Self.validatedWebURL(raw) else {
            resolve(id: id, ok: false, error: "无效的链接（仅支持 http/https）")
            return
        }
        DispatchQueue.main.async {
            UIApplication.shared.open(url, options: [:]) { success in
                if success {
                    self.resolve(id: id, ok: true, data: ["opened": true])
                } else {
                    self.resolve(id: id, ok: false, error: "无法打开系统浏览器")
                }
            }
        }
    }

    // MARK: - Common headers

    private func applyCommonHeaders(to req: inout URLRequest, url: URL, payload: [String: Any], isMedia: Bool) {
        let host = (url.host ?? "").lowercased()
        if isMedia {
            req.setValue(Self.defaultUA, forHTTPHeaderField: "User-Agent")
            if let scheme = url.scheme, let host = url.host {
                req.setValue("\(scheme)://\(host)/", forHTTPHeaderField: "Referer")
            }
        }
        for (k, v) in defaultHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if isMedia {
            for preset in Self.headerPresets where host.contains(preset.domain) {
                req.setValue(preset.referer, forHTTPHeaderField: "Referer")
                break
            }
        }
        if let ua = payload["userAgent"] as? String, !ua.isEmpty {
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
        }
        if let referer = payload["referer"] as? String, !referer.isEmpty {
            req.setValue(referer, forHTTPHeaderField: "Referer")
        }
        if let headers = payload["headers"] as? [String: String] {
            for (k, v) in headers {
                req.setValue(v, forHTTPHeaderField: k)
            }
        }
    }

    // MARK: - HTTP request

    private func handleHttpRequest(id: String, payload: [String: Any]) {
        guard let urlStr = payload["url"] as? String,
              let url = URL(string: urlStr) else {
            return resolve(id: id, ok: false, error: "无效的 URL")
        }

        let method = (payload["method"] as? String ?? "GET").uppercased()
        let responseType = (payload["responseType"] as? String ?? "auto").lowercased()
        let cacheTTL = (payload["cacheTTL"] as? NSNumber)?.doubleValue ?? 0
        let cacheKey = "\(method)|\(urlStr)|\(payload["body"] ?? "")"

        if cacheTTL > 0, method == "GET" {
            responseCacheLock.lock()
            let hit = responseCache[cacheKey]
            responseCacheLock.unlock()
            if let hit = hit, hit.expires > Date() {
                return resolve(id: id, ok: true, data: hit.value)
            }
        }

        let timeout = (payload["timeout"] as? NSNumber)?.doubleValue ?? 30
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        applyCommonHeaders(to: &req, url: url, payload: payload, isMedia: false)

        if let bodyStr = payload["body"] as? String {
            req.httpBody = bodyStr.data(using: .utf8)
        } else if let bodyObj = payload["body"] {
            if let data = try? JSONSerialization.data(withJSONObject: bodyObj) {
                req.httpBody = data
                if req.value(forHTTPHeaderField: "Content-Type") == nil {
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                }
            }
        }

        Self.networkSession.dataTask(with: req) { data, response, error in
            if let error = error {
                return self.resolve(id: id, ok: false, error: error.localizedDescription)
            }
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            let rawData = data ?? Data()
            var respHeaders: [String: String] = [:]
            if let all = http?.allHeaderFields {
                for (k, v) in all {
                    respHeaders["\(k)"] = "\(v)"
                }
            }
            var result: [String: Any] = [
                "status": status,
                "headers": respHeaders,
                "finalUrl": http?.url?.absoluteString ?? urlStr
            ]
            if responseType == "json" {
                if let obj = try? JSONSerialization.jsonObject(with: rawData, options: [.fragmentsAllowed]) {
                    result["json"] = obj
                } else {
                    result["body"] = String(data: rawData, encoding: .utf8) ?? ""
                }
            } else {
                result["body"] = String(data: rawData, encoding: .utf8) ?? ""
            }

            if cacheTTL > 0, method == "GET" {
                self.responseCacheLock.lock()
                self.responseCache[cacheKey] = (Date().addingTimeInterval(cacheTTL), result)
                self.responseCacheLock.unlock()
            }
            self.resolve(id: id, ok: true, data: result)
        }.resume()
    }

    // MARK: - Generic download engine

    private func cacheKey(for urlString: String) -> String {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        return digest.map { String(format: "%02x", $0) }.prefix(24).joined()
    }

    private func sanitizeCacheKey(_ raw: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let s = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return s.isEmpty ? "file" : String(s.prefix(64))
    }

    private func mimeExtension(_ mime: String?) -> String? {
        guard let mime = mime?.lowercased() else { return nil }
        if mime.contains("mp4") { return ".mp4" }
        if mime.contains("quicktime") { return ".mov" }
        if mime.contains("webm") { return ".webm" }
        if mime.contains("jpeg") || mime.contains("jpg") { return ".jpg" }
        if mime.contains("png") { return ".png" }
        if mime.contains("gif") { return ".gif" }
        if mime.contains("webp") { return ".webp" }
        return nil
    }

    private func isAllowedCacheFile(_ fileURL: URL) -> Bool {
        guard let cacheDir = cacheDirectory?.standardizedFileURL else { return false }
        return fileURL.standardizedFileURL.deletingLastPathComponent() == cacheDir
    }

    private func existingCacheFile(for urlString: String, payload: [String: Any]) -> URL? {
        guard let cacheDir = cacheDirectory else { return nil }
        let key = sanitizeCacheKey((payload["cacheKey"] as? String) ?? cacheKey(for: urlString))
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        guard let match = files.first(where: { $0.lastPathComponent.hasPrefix(key) }) else { return nil }
        let size = (try? match.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return size > 0 ? match : nil
    }

    private func handleDownloadFile(id: String, payload: [String: Any]) {
        guard let urlStr = payload["url"] as? String,
              let url = URL(string: urlStr) else {
            return resolve(id: id, ok: false, error: "无效的下载链接")
        }
        guard let cacheDir = cacheDirectory else {
            return resolve(id: id, ok: false, error: "缓存目录不可用")
        }
        do {
            try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            try (cacheDir as NSURL).setResourceValue(true, forKey: .isExcludedFromBackupKey)
        } catch {
            return resolve(id: id, ok: false, error: "创建缓存目录失败: \(error.localizedDescription)")
        }

        if let cached = existingCacheFile(for: urlStr, payload: payload) {
            let size = (try? cached.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return resolve(id: id, ok: true, data: [
                "filePath": cached.path,
                "localUrl": cached.absoluteString,
                "cached": true,
                "size": size
            ])
        }

        downloadToCache(id: id, url: url, urlString: urlStr, payload: payload) { result in
            switch result {
            case .success(let fileURL, let size, let cached):
                self.resolve(id: id, ok: true, data: [
                    "filePath": fileURL.path,
                    "localUrl": fileURL.absoluteString,
                    "cached": cached,
                    "size": size
                ])
            case .failure(let message):
                self.resolve(id: id, ok: false, error: message)
            }
        }
    }

    private enum DownloadResult {
        case success(URL, Int64, Bool)
        case failure(String)
    }

    private func downloadToCache(
        id: String,
        url: URL,
        urlString: String,
        payload: [String: Any],
        completion: @escaping (DownloadResult) -> Void
    ) {
        guard let cacheDir = cacheDirectory else {
            return completion(.failure("缓存目录不可用"))
        }
        let fm = FileManager.default
        let key = sanitizeCacheKey((payload["cacheKey"] as? String) ?? cacheKey(for: urlString))
        let explicitExt = (payload["fileName"] as? String).flatMap { ext -> String? in
            let e = (ext as NSString).pathExtension.lowercased()
            return e.isEmpty ? nil : "." + e
        }

        var headReq = URLRequest(url: url, timeoutInterval: 30)
        headReq.httpMethod = "HEAD"
        applyCommonHeaders(to: &headReq, url: url, payload: payload, isMedia: true)

        Self.networkSession.dataTask(with: headReq) { _, response, error in
            let http = response as? HTTPURLResponse
            let total = http?.expectedContentLength ?? -1
            let acceptRanges = (http?.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased().contains("bytes")
            let ext = explicitExt
                ?? self.mimeExtension(http?.mimeType)
                ?? (url.pathExtension.isEmpty ? "" : "." + url.pathExtension)
            let target = cacheDir.appendingPathComponent(key + ext)

            if error == nil && total > 512 * 1024 && acceptRanges && http?.statusCode == 200 {
                let chunks = total > 2 * 1024 * 1024 ? 5 : 3
                self.downloadInChunks(
                    id: id,
                    url: url,
                    payload: payload,
                    target: target,
                    total: total,
                    chunkCount: chunks,
                    completion: completion
                )
                return
            }

            // Single-connection fallback (still uses tuned session + smart headers)
            var req = URLRequest(url: url, timeoutInterval: 180)
            req.httpMethod = "GET"
            self.applyCommonHeaders(to: &req, url: url, payload: payload, isMedia: true)
            Self.networkSession.downloadTask(with: req) { tempURL, resp, downloadError in
                if let downloadError = downloadError {
                    return completion(.failure("下载失败: \(downloadError.localizedDescription)"))
                }
                if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
                    return completion(.failure("下载失败: HTTP \(http.statusCode)"))
                }
                guard let tempURL = tempURL else {
                    return completion(.failure("下载文件为空"))
                }
                do {
                    try? fm.removeItem(at: target)
                    try fm.moveItem(at: tempURL, to: target)
                    let size = (try target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    let size64 = Int64(size)
                    self.reportProgress(id: id, received: size64, total: size64)
                    completion(.success(target, size64, false))
                } catch {
                    completion(.failure("保存缓存失败: \(error.localizedDescription)"))
                }
            }.resume()
        }.resume()
    }

    private func downloadInChunks(
        id: String,
        url: URL,
        payload: [String: Any],
        target: URL,
        total: Int64,
        chunkCount: Int,
        completion: @escaping (DownloadResult) -> Void
    ) {
        let fm = FileManager.default
        guard fm.createFile(atPath: target.path, contents: Data(), attributes: nil),
              let handle = try? FileHandle(forWritingTo: target) else {
            return completion(.failure("无法创建下载文件"))
        }

        let chunkSize = total / Int64(chunkCount)
        let group = DispatchGroup()
        let lock = NSLock()
        var received: Int64 = 0
        var firstError: String?

        for i in 0..<chunkCount {
            let start = chunkSize * Int64(i)
            let end = (i == chunkCount - 1) ? total - 1 : (start + chunkSize - 1)
            var req = URLRequest(url: url, timeoutInterval: 120)
            req.httpMethod = "GET"
            req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
            applyCommonHeaders(to: &req, url: url, payload: payload, isMedia: true)

            group.enter()
            Self.networkSession.dataTask(with: req) { data, resp, err in
                defer { group.leave() }
                lock.lock()
                if let err = err {
                    if firstError == nil { firstError = err.localizedDescription }
                } else if let http = resp as? HTTPURLResponse, http.statusCode != 206 {
                    if firstError == nil { firstError = "服务器不支持分片 (HTTP \(http.statusCode))" }
                } else if let data = data {
                    do {
                        try handle.seek(toOffset: UInt64(start))
                        try handle.write(contentsOf: data)
                        received += Int64(data.count)
                        self.reportProgress(id: id, received: received, total: total)
                    } catch {
                        if firstError == nil { firstError = error.localizedDescription }
                    }
                }
                lock.unlock()
            }.resume()
        }

        group.notify(queue: .global()) {
            try? handle.close()
            if let err = firstError {
                try? fm.removeItem(at: target)
                return completion(.failure("下载失败: \(err)"))
            }
            completion(.success(target, total, false))
        }
    }

    private func reportProgress(id: String, received: Int64, total: Int64) {
        DispatchQueue.main.async {
            let js = "window.__DamengBoxProgress && window.__DamengBoxProgress(\"\(id)\", \(received), \(total));"
            self.webView?.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    private func clearDownloadCache(id: String) {
        guard let cacheDir = cacheDirectory else {
            return resolve(id: id, ok: true, data: ["cleared": true])
        }
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) {
            for f in files {
                try? fm.removeItem(at: f)
            }
        }
        responseCacheLock.lock()
        responseCache.removeAll()
        responseCacheLock.unlock()
        resolve(id: id, ok: true, data: ["cleared": true])
    }

    // MARK: - Save to Photos

    private func handleSaveVideo(id: String, payload: [String: Any]) {
        ensurePhotoPermission { granted in
            guard granted else {
                return self.resolve(id: id, ok: false, error: "请在系统设置中允许访问相册")
            }
            if let filePath = payload["filePath"] as? String {
                let localURL = URL(fileURLWithPath: filePath)
                guard self.isAllowedCacheFile(localURL) else {
                    return self.resolve(id: id, ok: false, error: "无效的本地文件路径")
                }
                return self.writeVideoToLibrary(id: id, fileURL: localURL)
            }
            let urlString = (payload["url"] as? String) ?? (payload["source"] as? String) ?? ""
            guard let url = URL(string: urlString) else {
                return self.resolve(id: id, ok: false, error: "无效的视频链接")
            }
            if let cached = self.existingCacheFile(for: urlString, payload: payload) {
                return self.writeVideoToLibrary(id: id, fileURL: cached)
            }
            self.downloadToCache(id: id, url: url, urlString: urlString, payload: payload) { result in
                switch result {
                case .success(let fileURL, _, _):
                    self.writeVideoToLibrary(id: id, fileURL: fileURL)
                case .failure(let message):
                    self.resolve(id: id, ok: false, error: message)
                }
            }
        }
    }

    private func writeVideoToLibrary(id: String, fileURL: URL) {
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
        }) { success, err in
            if success {
                self.resolve(id: id, ok: true, data: ["saved": true])
            } else {
                self.resolve(id: id, ok: false, error: err?.localizedDescription ?? "写入相册失败")
            }
        }
    }

    private func handleSaveImage(id: String, payload: [String: Any]) {
        let source = (payload["source"] as? String) ?? (payload["url"] as? String) ?? ""
        ensurePhotoPermission { granted in
            guard granted else {
                return self.resolve(id: id, ok: false, error: "请在系统设置中允许访问相册")
            }
            if source.hasPrefix("data:image"),
               let comma = source.firstIndex(of: ",") {
                let b64 = String(source[source.index(after: comma)...])
                guard let data = Data(base64Encoded: b64),
                      let image = UIImage(data: data) else {
                    return self.resolve(id: id, ok: false, error: "Base64 图片解析失败")
                }
                return self.writeImageToLibrary(id: id, image: image)
            }
            guard let url = URL(string: source) else {
                return self.resolve(id: id, ok: false, error: "无效的图片地址")
            }
            if let cached = self.existingCacheFile(for: source, payload: payload),
               let image = UIImage(contentsOfFile: cached.path) {
                return self.writeImageToLibrary(id: id, image: image)
            }
            self.downloadToCache(id: id, url: url, urlString: source, payload: payload) { result in
                switch result {
                case .success(let fileURL, _, _):
                    if let image = UIImage(contentsOfFile: fileURL.path) {
                        self.writeImageToLibrary(id: id, image: image)
                    } else {
                        self.resolve(id: id, ok: false, error: "图片数据无效")
                    }
                case .failure(let message):
                    self.resolve(id: id, ok: false, error: message)
                }
            }
        }
    }

    private func writeImageToLibrary(id: String, image: UIImage) {
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        }) { success, err in
            if success {
                self.resolve(id: id, ok: true, data: ["saved": true])
            } else {
                self.resolve(id: id, ok: false, error: err?.localizedDescription ?? "写入相册失败")
            }
        }
    }

    private func ensurePhotoPermission(completion: @escaping (Bool) -> Void) {
        if #available(iOS 14, *) {
            let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            if status == .authorized || status == .limited {
                completion(true)
            } else if status == .notDetermined {
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { newStatus in
                    completion(newStatus == .authorized || newStatus == .limited)
                }
            } else {
                completion(false)
            }
        } else {
            let status = PHPhotoLibrary.authorizationStatus()
            if status == .authorized {
                completion(true)
            } else {
                PHPhotoLibrary.requestAuthorization { completion($0 == .authorized) }
            }
        }
    }

    // MARK: - Native storage (per mini-app, outside the app folder so updates keep it)

    private let storageLock = NSLock()
    private var storageCache: [String: Any]?

    private func loadStorageDict() -> [String: Any] {
        if let cache = storageCache { return cache }
        guard let appID = appID else { return [:] }
        let file = MiniAppDataStore.storageFile(for: appID)
        if let data = try? Data(contentsOf: file),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            storageCache = obj
            return obj
        }
        storageCache = [:]
        return [:]
    }

    private func persistStorageDict(_ dict: [String: Any]) {
        guard let appID = appID else { return }
        storageCache = dict
        let file = MiniAppDataStore.storageFile(for: appID)
        if let data = try? JSONSerialization.data(withJSONObject: dict, options: []) {
            try? data.write(to: file, options: [.atomic])
        }
    }

    private func handleStorageGet(id: String, payload: [String: Any]) {
        let key = payload["key"] as? String ?? ""
        storageLock.lock()
        let dict = loadStorageDict()
        let value = dict[key]
        storageLock.unlock()
        if let value = value {
            resolve(id: id, ok: true, data: value)
        } else {
            resolve(id: id, ok: true, data: NSNull())
        }
    }

    private func handleStorageSet(id: String, payload: [String: Any]) {
        let key = payload["key"] as? String ?? ""
        guard !key.isEmpty else {
            return resolve(id: id, ok: false, error: "storage key 不能为空")
        }
        let value: Any = payload["value"] ?? NSNull()
        guard JSONSerialization.isValidJSONObject(["v": value]) else {
            return resolve(id: id, ok: false, error: "storage value 必须是 JSON 可序列化的值")
        }
        storageLock.lock()
        var dict = loadStorageDict()
        dict[key] = value
        persistStorageDict(dict)
        storageLock.unlock()
        resolve(id: id, ok: true, data: true)
    }

    private func handleStorageRemove(id: String, payload: [String: Any]) {
        let key = payload["key"] as? String ?? ""
        storageLock.lock()
        var dict = loadStorageDict()
        dict.removeValue(forKey: key)
        persistStorageDict(dict)
        storageLock.unlock()
        resolve(id: id, ok: true, data: true)
    }

    private func handleStorageKeys(id: String) {
        storageLock.lock()
        let keys = Array(loadStorageDict().keys)
        storageLock.unlock()
        resolve(id: id, ok: true, data: keys)
    }

    private func handleStorageClear(id: String) {
        storageLock.lock()
        persistStorageDict([:])
        storageLock.unlock()
        resolve(id: id, ok: true, data: true)
    }

    private func resolve(id: String, ok: Bool, data: Any? = nil, error: String? = nil) {
        DispatchQueue.main.async {
            guard let webView = self.webView else { return }
            let jsonData: String
            if let data = data,
               let serialized = try? JSONSerialization.data(withJSONObject: ["v": data]),
               let objStr = String(data: serialized, encoding: .utf8) {
                jsonData = "(\(objStr)).v"
            } else if let str = data as? String,
                      let serialized = try? JSONSerialization.data(withJSONObject: [str]),
                      let arrStr = String(data: serialized, encoding: .utf8) {
                jsonData = "(\(arrStr))[0]"
            } else if let b = data as? Bool {
                jsonData = b ? "true" : "false"
            } else {
                jsonData = "null"
            }

            let errStr: String
            if let error = error,
               let serialized = try? JSONSerialization.data(withJSONObject: [error]),
               let arrStr = String(data: serialized, encoding: .utf8) {
                errStr = "(\(arrStr))[0]"
            } else {
                errStr = "null"
            }

            let js = "window.__DamengBoxResolve(\"\(id)\", \(ok ? "true" : "false"), \(jsonData), \(errStr));"
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }
}
