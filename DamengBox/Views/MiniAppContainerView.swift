import SwiftUI
import WebKit
import UIKit

struct MiniAppContainerView: View {
    let app: MiniAppItem
    let onClose: () -> Void

    @State private var toastText: String?
    @State private var closeButtonVisible: Bool = true
    @State private var showExitConfirm: Bool = false
    @State private var ballOffset: CGSize = .zero
    @GestureState private var dragDelta: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            CachedMiniAppWebView(
                app: app,
                onClose: onClose,
                onToast: showToast,
                onSetCloseButtonVisible: { visible in
                    withAnimation(.easeInOut(duration: 0.18)) {
                        closeButtonVisible = visible
                    }
                },
                onEscapeGesture: {
                    showExitConfirm = true
                }
            )
            .ignoresSafeArea(edges: app.fullscreen ? .all : .bottom)

            // Semi-transparent draggable close ball (can be hidden by manifest.json or JS API)
            if closeButtonVisible {
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.black.opacity(0.45))
                        .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 1))
                        .clipShape(Circle())
                }
                .padding(.top, app.fullscreen ? 12 : 10)
                .padding(.trailing, 14)
                .offset(x: ballOffset.width + dragDelta.width, y: ballOffset.height + dragDelta.height)
                .gesture(
                    DragGesture()
                        .updating($dragDelta) { value, state, _ in
                            state = value.translation
                        }
                        .onEnded { value in
                            ballOffset.width += value.translation.width
                            ballOffset.height += value.translation.height
                        }
                )
                .transition(.opacity)
            }

            if let toast = toastText {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.subheadline)
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.82))
                        .cornerRadius(10)
                        .padding(.bottom, 32)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .statusBar(hidden: app.fullscreen)
        .onAppear {
            let threeFingerOn = AppSettings.threeFingerExitEnabled
            closeButtonVisible = app.showCloseButton || !threeFingerOn
            AppDelegate.setOrientation(app.orientation)
            if !app.showCloseButton && threeFingerOn {
                showToast("三指轻点屏幕可随时返回首页")
            }
        }
        .onDisappear {
            AppDelegate.setOrientation("portrait")
        }
        .confirmationDialog("返回大梦软件盒首页？", isPresented: $showExitConfirm, titleVisibility: .visible) {
            Button("返回首页") {
                onClose()
            }
            if !closeButtonVisible {
                Button("显示右上角关闭按钮") {
                    withAnimation { closeButtonVisible = true }
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func showToast(_ text: String) {
        withAnimation { toastText = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            withAnimation {
                if toastText == text {
                    toastText = nil
                }
            }
        }
    }
}

/// Mutable callback holder so a cached WKWebView can be rebound on every presentation.
final class WebViewCallbacks {
    var onClose: (() -> Void)?
    var onToast: ((String) -> Void)?
    var onSetCloseButtonVisible: ((Bool) -> Void)?
    var onEscapeGesture: (() -> Void)?
}

/// One persistent WKWebView runtime per mini-app id, keeping network connections and JS state warm.
final class MiniAppWebViewRuntime: NSObject, WKUIDelegate, UIGestureRecognizerDelegate {
    let appID: String
    let webView: WKWebView
    let bridge: NativeBridge
    let callbacks = WebViewCallbacks()
    private var escapeTap: UITapGestureRecognizer?

    init(app: MiniAppItem) {
        self.appID = app.id
        let controller = WKUserContentController()
        let script = WKUserScript(
            source: NativeBridge.injectedScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        controller.addUserScript(script)
        let b = NativeBridge()
        self.bridge = b
        controller.add(b, name: NativeBridge.handlerName)

        let config = WKWebViewConfiguration()
        config.userContentController = controller
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")

        let wv = WKWebView(frame: .zero, configuration: config)
        self.webView = wv
        super.init()

        let cacheDir = app.rootURL.appendingPathComponent(".cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try? (cacheDir as NSURL).setResourceValue(true, forKey: .isExcludedFromBackupKey)
        b.cacheDirectory = cacheDir
        b.appID = app.id
        b.defaultHeaders = app.defaultHeaders
        b.webView = wv

        // Captures only the callback box (no reference to self) to avoid a retain cycle.
        let cb = callbacks
        b.onClose = { cb.onClose?() }
        b.onToast = { msg in cb.onToast?(msg) }
        b.onSetCloseButtonVisible = { visible in cb.onSetCloseButtonVisible?(visible) }

        wv.isOpaque = false
        wv.backgroundColor = .black
        wv.uiDelegate = self
        wv.scrollView.bounces = !app.fullscreen
        wv.scrollView.contentInsetAdjustmentBehavior = app.fullscreen ? .never : .automatic

        // Safe emergency exit: three-finger tap anywhere on screen (can be disabled in Settings)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleEscapeTap(_:)))
        tap.numberOfTouchesRequired = 3
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false
        tap.delegate = self
        tap.isEnabled = AppSettings.threeFingerExitEnabled
        wv.addGestureRecognizer(tap)
        self.escapeTap = tap

        wv.loadFileURL(app.entryURL, allowingReadAccessTo: app.rootURL)
    }

    func setThreeFingerEnabled(_ enabled: Bool) {
        escapeTap?.isEnabled = enabled
    }

    @objc func handleEscapeTap(_ gesture: UITapGestureRecognizer) {
        if gesture.state == .ended {
            DispatchQueue.main.async {
                self.callbacks.onEscapeGesture?()
            }
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    private func topViewController() -> UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first(where: { $0.isKeyWindow })?
            .rootViewController
            .flatMap { root in
                var top = root
                while let presented = top.presentedViewController {
                    top = presented
                }
                return top
            }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard let vc = topViewController() else { return completionHandler() }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        vc.present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard let vc = topViewController() else { return completionHandler(false) }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
        vc.present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        guard let vc = topViewController() else { return completionHandler(nil) }
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in
            completionHandler(alert.textFields?.first?.text)
        })
        vc.present(alert, animated: true)
    }
}

/// LRU pool keeps up to 3 mini-app WebViews alive; per-id isolation prevents localStorage leakage.
final class MiniAppWebViewPool {
    static let shared = MiniAppWebViewPool()
    private var runtimes: [String: MiniAppWebViewRuntime] = [:]
    private var order: [String] = []
    private let maxCount = 3

    func runtime(for app: MiniAppItem) -> MiniAppWebViewRuntime {
        if let existing = runtimes[app.id] {
            touch(app.id)
            return existing
        }
        let rt = MiniAppWebViewRuntime(app: app)
        runtimes[app.id] = rt
        order.append(app.id)
        trim()
        return rt
    }

    func existingRuntime(for id: String) -> MiniAppWebViewRuntime? {
        runtimes[id]
    }

    func evict(_ id: String) {
        runtimes.removeValue(forKey: id)
        order.removeAll { $0 == id }
    }

    func applyThreeFingerSetting() {
        let enabled = AppSettings.threeFingerExitEnabled
        for (_, runtime) in runtimes {
            runtime.setThreeFingerEnabled(enabled)
        }
    }

    private func touch(_ id: String) {
        order.removeAll { $0 == id }
        order.append(id)
    }

    private func trim() {
        while order.count > maxCount {
            let id = order.removeFirst()
            runtimes.removeValue(forKey: id)
        }
    }
}

private struct CachedMiniAppWebView: UIViewRepresentable {
    let app: MiniAppItem
    let onClose: () -> Void
    let onToast: (String) -> Void
    let onSetCloseButtonVisible: (Bool) -> Void
    let onEscapeGesture: () -> Void

    func makeUIView(context: Context) -> WKWebView {
        let rt = MiniAppWebViewPool.shared.runtime(for: app)
        bind(rt)
        return rt.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if let rt = MiniAppWebViewPool.shared.existingRuntime(for: app.id) {
            bind(rt)
        }
    }

    private func bind(_ rt: MiniAppWebViewRuntime) {
        rt.callbacks.onClose = onClose
        rt.callbacks.onToast = onToast
        rt.callbacks.onSetCloseButtonVisible = onSetCloseButtonVisible
        rt.callbacks.onEscapeGesture = onEscapeGesture
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: ()) {
        uiView.removeFromSuperview()
    }
}
