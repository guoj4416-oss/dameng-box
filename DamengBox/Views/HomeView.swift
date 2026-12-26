import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @StateObject private var store = MiniAppStore()
    @State private var activeApp: MiniAppItem?
    @State private var showImporter = false
    @State private var showGuide = false
    @State private var searchText = ""
    @State private var alertMessage: String?

    private let columns = [
        GridItem(.adaptive(minimum: 100), spacing: 16)
    ]

    private var filteredApps: [MiniAppItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.apps }
        return store.apps.filter {
            $0.name.localizedCaseInsensitiveContains(q) ||
            $0.description.localizedCaseInsensitiveContains(q) ||
            $0.category.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Welcome card
                    VStack(alignment: .leading, spacing: 6) {
                        Text("离线工具与横屏游戏盒子")
                            .font(.headline)
                        Text("点右上角 + 导入任意 .zip 小程序或小游戏，免证书、免重装、支持自动横竖屏与原生相册保存。")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(14)

                    // App grid
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(filteredApps) { app in
                            Button {
                                activeApp = app
                            } label: {
                                VStack(spacing: 8) {
                                    ZStack(alignment: .topTrailing) {
                                        Text(app.icon)
                                            .font(.system(size: 38))
                                            .frame(width: 72, height: 72)
                                            .background(Color(.secondarySystemBackground))
                                            .cornerRadius(18)

                                        if app.orientation == "landscape" {
                                            Text("横屏")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(Color.blue)
                                                .cornerRadius(6)
                                                .offset(x: 4, y: -4)
                                        }
                                    }

                                    Text(app.name)
                                        .font(.caption)
                                        .fontWeight(.medium)
                                        .foregroundColor(.primary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                }
                            }
                            .contextMenu {
                                Button {
                                    activeApp = app
                                } label: {
                                    Label("打开", systemImage: "play.fill")
                                }
                                if !app.isBuiltIn {
                                    Button(role: .destructive) {
                                        store.deleteApp(app)
                                    } label: {
                                        Label("删除此小程序", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                    .padding(.top, 4)

                    if filteredApps.isEmpty {
                        Text("没有找到匹配的小程序")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 24)
                    }
                }
                .padding(16)
            }
            .navigationTitle("大梦软件盒")
            .searchable(text: $searchText, prompt: "搜索工具或游戏")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showGuide = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showImporter = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.zip],
                allowsMultipleSelection: false
            ) { result in
                handleImport(result)
            }
            .fullScreenCover(item: $activeApp) { app in
                MiniAppContainerView(app: app) {
                    activeApp = nil
                }
            }
            .sheet(isPresented: $showGuide) {
                GuideSheetView()
            }
            .alert("提示", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
        }
        .navigationViewStyle(.stack)
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let imported = try store.importZip(from: url)
                alertMessage = "已成功导入「\(imported.name)」（\(imported.orientationLabel)）"
            } catch {
                alertMessage = "导入失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            alertMessage = "选择文件失败：\(error.localizedDescription)"
        }
    }
}

private struct GuideSheetView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("如何添加新工具或横屏游戏")) {
                    Text("1. 将网页工具或 H5/Cocos/Godot 游戏打包成 .zip 文件。")
                    Text("2. 根目录放置 index.html 和可选的 manifest.json。")
                    Text("3. 点首页右上角 + 导入即可，无需重新安装大梦软件盒。")
                }
                .font(.subheadline)

                Section(header: Text("manifest.json 示例")) {
                    Text("""
                    {
                      "id": "my-game",
                      "name": "我的横屏游戏",
                      "icon": "🎮",
                      "orientation": "landscape",
                      "fullscreen": true,
                      "entry": "index.html"
                    }
                    """)
                    .font(.system(.caption, design: .monospaced))
                }

                Section(header: Text("可用的原生能力 (window.DamengBox)")) {
                    Text("• saveVideoToPhotos(url) — 下载视频并存入相册")
                    Text("• saveImageToPhotos(src) — 保存图片到相册")
                    Text("• getClipboard() / copyText(text) — 剪贴板读写")
                    Text("• httpRequest(options) — 原生请求（无跨域限制）")
                    Text("• setOrientation('landscape'|'portrait'|'auto')")
                    Text("• toast(msg) / close()")
                }
                .font(.footnote)
            }
            .navigationTitle("开发与导入说明")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
