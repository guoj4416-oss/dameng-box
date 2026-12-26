import SwiftUI
import WebKit

struct MiniAppContainerView: View {
    let app: MiniAppItem
    let onClose: () -> Void

    @State private var toastText: String?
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
                onToast: showToast
            )
            .ignoresSafeArea(edges: app.fullscreen ? .all : .bottom)

            // Semi-transparent draggable close ball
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
            AppDelegate.setOrientation(app.orientation)
        }
        .onDisappear {
            AppDelegate.setOrientation("portrait")
        }
    }

    private func showToast(_ text: String) {
        withAnimation { toastText = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation {
                if toastText == text {
                    toastText = nil
                }
            }
        }
    }
}

private struct MiniAppWebView: UIViewRepresentable {
    let entryURL: URL
    let readAccessURL: URL
    let fullscreen: Bool
    let onClose: () -> Void
    let onToast: (String) -> Void

    func makeCoordinator() -> NativeBridge {
        let bridge = NativeBridge()
        bridge.onClose = onClose
        bridge.onToast = onToast
        return bridge
    }

    func makeUIView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        let script = WKUserScript(
            source: NativeBridge.injectedScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        controller.addUserScript(script)
        controller.add(context.coordinator, name: NativeBridge.handlerName)

        let config = WKWebViewConfiguration()
        config.userContentController = controller
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.bounces = !fullscreen
        webView.scrollView.contentInsetAdjustmentBehavior = fullscreen ? .never : .automatic
        context.coordinator.webView = webView

        webView.loadFileURL(entryURL, allowingReadAccessTo: readAccessURL)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: NativeBridge) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: NativeBridge.handlerName)
    }
}
