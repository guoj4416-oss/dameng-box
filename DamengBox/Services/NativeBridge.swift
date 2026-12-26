import Foundation
import WebKit
import UIKit
import Photos

final class NativeBridge: NSObject, WKScriptMessageHandler {
    static let handlerName = "DamengBoxBridge"

    weak var webView: WKWebView?
    var onClose: (() -> Void)?
    var onToast: ((String) -> Void)?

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

      window.DamengBox = {
        version: '1.0.0',
        isNativeBox: true,
        getClipboard: () => call('getClipboard'),
        copyText: (text) => call('copyText', { text: String(text || '') }),
        httpRequest: (options) => call('httpRequest', options || {}),
        saveVideoToPhotos: (url) => call('saveVideoToPhotos', { url: String(url || '') }),
        saveImageToPhotos: (urlOrBase64) => call('saveImageToPhotos', { source: String(urlOrBase64 || '') }),
        setOrientation: (mode) => call('setOrientation', { mode: String(mode || 'portrait') }),
        toast: (message) => call('toast', { message: String(message || '') }),
        close: () => call('close')
      };
    })();
    """

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.handlerName,
              let body = message.body as? [String: Any],
              let id = body["id"] as? String,
              let action = body["action"] as? String else { return }

        let payload = body["payload"] as? [String: Any] ?? [:]

        switch action {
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

        case "close":
            DispatchQueue.main.async { self.onClose?() }
            resolve(id: id, ok: true, data: true)

        case "httpRequest":
            handleHttpRequest(id: id, payload: payload)

        case "saveVideoToPhotos":
            let urlStr = payload["url"] as? String ?? ""
            handleSaveVideo(id: id, urlString: urlStr)

        case "saveImageToPhotos":
            let src = payload["source"] as? String ?? ""
            handleSaveImage(id: id, source: src)

        default:
            resolve(id: id, ok: false, error: "未知接口: \(action)")
        }
    }

    private func handleHttpRequest(id: String, payload: [String: Any]) {
        guard let urlStr = payload["url"] as? String,
              let url = URL(string: urlStr) else {
            return resolve(id: id, ok: false, error: "无效的 URL")
        }

        var req = URLRequest(url: url, timeoutInterval: 30)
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
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            self.resolve(id: id, ok: true, data: ["status": status, "body": text])
        }.resume()
    }

    private func handleSaveVideo(id: String, urlString: String) {
        guard let url = URL(string: urlString) else {
            return resolve(id: id, ok: false, error: "无效的视频链接")
        }

        ensurePhotoPermission { granted in
            guard granted else {
                return self.resolve(id: id, ok: false, error: "请在系统设置中允许访问相册")
            }
            var req = URLRequest(url: url, timeoutInterval: 120)
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")

            URLSession.shared.downloadTask(with: req) { tempURL, _, error in
                if let error = error {
                    return self.resolve(id: id, ok: false, error: "下载失败: \(error.localizedDescription)")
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

    private func handleSaveImage(id: String, source: String) {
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
            URLSession.shared.dataTask(with: url) { data, _, error in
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
