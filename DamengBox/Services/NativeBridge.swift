import Foundation
import WebKit
import UIKit
import Photos

final class NativeBridge: NSObject, WKScriptMessageHandler {
    static let handlerName = "DamengBoxBridge"

    weak var webView: WKWebView?
    var onClose: (() -> Void)?
    var onToast: ((String) -> Void)?
    var onSetCloseButtonVisible: ((Bool) -> Void)?

    /// JavaScript injected before any page script runs so `window.DamengBox` is always ready.
    static let injectedScript: String = """
    (function () {
      if (window.DamengBox) return;
      const pending = {};
      let seq = 1;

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

      const api = {
        version: '1.2.0',
        isNativeBox: true,
        supports: (name) => typeof api[name] === 'function',
        getDeviceInfo: () => call('getDeviceInfo'),
        getClipboard: () => call('getClipboard'),
        copyText: (text) => call('copyText', { text: String(text || '') }),
        httpRequest: (options) => call('httpRequest', options || {}),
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
        close: () => call('close')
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
                "boxVersion": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.0"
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

        case "httpRequest":
            handleHttpRequest(id: id, payload: payload)

        case "saveVideoToPhotos":
            handleSaveVideo(id: id, payload: payload)

        case "saveImageToPhotos":
            handleSaveImage(id: id, payload: payload)

        default:
            resolve(id: id, ok: false, error: "未知接口: \(action)")
        }
    }

    private func handleHttpRequest(id: String, payload: [String: Any]) {
        guard let urlStr = payload["url"] as? String,
              let url = URL(string: urlStr) else {
            return resolve(id: id, ok: false, error: "无效的 URL")
        }

        let timeout = payload["timeout"] as? Double ?? 30
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = (payload["method"] as? String ?? "GET").uppercased()

        if let headers = payload["headers"] as? [String: String] {
            for (k, v) in headers {
                req.setValue(v, forHTTPHeaderField: k)
            }
        }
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

        URLSession.shared.dataTask(with: req) { data, response, error in
            if let error = error {
                return self.resolve(id: id, ok: false, error: error.localizedDescription)
            }
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            var respHeaders: [String: String] = [:]
            if let all = http?.allHeaderFields {
                for (k, v) in all {
                    respHeaders["\(k)"] = "\(v)"
                }
            }
            self.resolve(id: id, ok: true, data: [
                "status": status,
                "body": text,
                "headers": respHeaders,
                "finalUrl": http?.url?.absoluteString ?? urlStr
            ])
        }.resume()
    }

    private func handleSaveVideo(id: String, payload: [String: Any]) {
        let urlString = (payload["url"] as? String) ?? (payload["source"] as? String) ?? ""
        guard let url = URL(string: urlString) else {
            return resolve(id: id, ok: false, error: "无效的视频链接")
        }

        ensurePhotoPermission { granted in
            guard granted else {
                return self.resolve(id: id, ok: false, error: "请在系统设置中允许访问相册")
            }

            var req = URLRequest(url: url, timeoutInterval: 180)
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")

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

            URLSession.shared.downloadTask(with: req) { tempURL, response, error in
                if let error = error {
                    return self.resolve(id: id, ok: false, error: "下载失败: \(error.localizedDescription)")
                }
                if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                    return self.resolve(id: id, ok: false, error: "下载失败: HTTP \(http.statusCode)")
                }
                guard let tempURL = tempURL else {
                    return self.resolve(id: id, ok: false, error: "下载文件为空")
                }

                let localMP4 = FileManager.default.temporaryDirectory
                    .appendingPathComponent("dm-video-\(UUID().uuidString).mp4")
                try? FileManager.default.removeItem(at: localMP4)
                do {
                    try FileManager.default.moveItem(at: tempURL, to: localMP4)
                } catch {
                    return self.resolve(id: id, ok: false, error: "保存临时文件失败: \(error.localizedDescription)")
                }

                PHPhotoLibrary.shared().performChanges({
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: localMP4)
                }) { success, err in
                    try? FileManager.default.removeItem(at: localMP4)
                    if success {
                        self.resolve(id: id, ok: true, data: ["saved": true])
                    } else {
                        self.resolve(id: id, ok: false, error: err?.localizedDescription ?? "写入相册失败")
                    }
                }
            }.resume()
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
                self.writeImageToLibrary(id: id, image: image)
                return
            }

            guard let url = URL(string: source) else {
                return self.resolve(id: id, ok: false, error: "无效的图片地址")
            }
            var req = URLRequest(url: url, timeoutInterval: 60)
            if let headers = payload["headers"] as? [String: String] {
                for (k, v) in headers {
                    req.setValue(v, forHTTPHeaderField: k)
                }
            }
            URLSession.shared.dataTask(with: req) { data, _, error in
                if let error = error {
                    return self.resolve(id: id, ok: false, error: "图片下载失败: \(error.localizedDescription)")
                }
                guard let data = data, let image = UIImage(data: data) else {
                    return self.resolve(id: id, ok: false, error: "图片数据无效")
                }
                self.writeImageToLibrary(id: id, image: image)
            }.resume()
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

    private func resolve(id: String, ok: Bool, data: Any? = nil, error: String? = nil) {
        DispatchQueue.main.async {
            guard let webView = self.webView else { return }
            let jsonData: String
            if let data = data, JSONSerialization.isValidJSONObject(["v": data]),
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
