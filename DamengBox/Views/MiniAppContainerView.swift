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

            MiniAppWebView(
                entryURL: app.entryURL,
                readAccessURL: app.rootURL,
                fullscreen: app.fullscreen,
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
            closeButtonVisible = app.showCloseButton
            AppDelegate.setOrientation(app.orientation)
            if !app.showCloseButton {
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

final class WebViewCoordinator: NSObject, WKUIDelegate, UIGestureRecognizerDelegate {
    let bridge: NativeBridge
    var onEscapeGesture: (() -> Void)?

    init(
        onClose: @escaping () -> Void,
        onToast: @escaping (String) -> Void,
        onSetCloseButtonVisible: @escaping (Bool) -> Void,
        onEscapeGesture: @escaping () -> Void
    ) {
        self.bridge = NativeBridge()
        self.onEscapeGesture = onEscapeGesture
        super.init()
        self.bridge.onClose = onClose
        self.bridge.onToast = onToast
        self.bridge.onSetCloseButtonVisible = onSetCloseButtonVisible
    }

    @objc func handleEscapeTap(_ gesture: UITapGestureRecognizer) {
        if gesture.state == .ended {
            DispatchQueue.main.async {
                self.onEscapeGesture?()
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

private struct MiniAppWebView: UIViewRepresentable {
    let entryURL: URL
    let readAccessURL: URL
    let fullscreen: Bool
    let onClose: () -> Void
    let onToast: (String) -> Void
    let onSetCloseButtonVisible: (Bool) -> Void
    let onEscapeGesture: () -> Void

    func makeCoordinator() -> WebViewCoordinator {
        WebViewCoordinator(
            onClose: onClose,
            onToast: onToast,
            onSetCloseButtonVisible: onSetCloseButtonVisible,
            onEscapeGesture: onEscapeGesture
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        let script = WKUserScript(
            source: NativeBridge.injectedScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        controller.addUserScript(script)
        controller.add(context.coordinator.bridge, name: NativeBridge.handlerName)

        let config = WKWebViewConfiguration()
        config.userContentController = controller
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.uiDelegate = context.coordinator
        webView.scrollView.bounces = !fullscreen
        webView.scrollView.contentInsetAdjustmentBehavior = fullscreen ? .never : .automatic
        context.coordinator.bridge.webView = webView

        // Safe emergency exit: three-finger tap anywhere on screen
        let escapeTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(WebViewCoordinator.handleEscapeTap(_:)))
        escapeTap.numberOfTouchesRequired = 3
        escapeTap.numberOfTapsRequired = 1
        escapeTap.cancelsTouchesInView = false
        escapeTap.delegate = context.coordinator
        webView.addGestureRecognizer(escapeTap)

        webView.loadFileURL(entryURL, allowingReadAccessTo: readAccessURL)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: WebViewCoordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: NativeBridge.handlerName)
    }
}
