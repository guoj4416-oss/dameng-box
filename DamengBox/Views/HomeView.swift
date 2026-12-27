import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct HomeView: View {
    @StateObject private var store = MiniAppStore()
    @StateObject private var storeManager = StoreManager()
    @State private var activeApp: MiniAppItem?
    @State private var showImporter = false
    @State private var showGuide = false
    @State private var showStore = false
    @State private var isManaging = false
    @State private var searchText = ""
    @State private var alertMessage: String?
    @State private var pendingDelete: MiniAppItem?
    @State private var pendingImport: PendingImport?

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
                    // Welcome / manage tip card
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(isManaging ? "管理模式（点红色按钮可删除/隐藏）" : "离线工具与横屏游戏盒子")
                                .font(.headline)
                            Spacer()
                            Text("共 \(store.apps.count) 个")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Text(isManaging
                             ? "内置示例删除后仅隐藏，可随时点“恢复内置示例”找回；已导入的小程序删除时会移除对应本地文件。"
                             : "支持同时导入无限个 .zip 小程序或横屏游戏；更新大梦软件盒时请直接覆盖安装，不会丢失任何数据。")
                            .font(.footnote)
                            .foregroundColor(.secondary)

                        if storeManager.updateCount > 0 {
                            Button {
                                showStore = true
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.down.circle.fill")
                                    Text("商店有 \(storeManager.updateCount) 个应用可更新，点此查看")
                                    Spacer()
                                }
                                .font(.footnote.weight(.semibold))
                                .foregroundColor(.blue)
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 2)
                        }

                        if isManaging && !store.hiddenBuiltInIds.isEmpty {
                            Button("恢复隐藏的内置示例") {
                                store.restoreAllBuiltIns()
                            }
                            .font(.footnote)
                            .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(14)

                    // App grid
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(filteredApps) { app in
                            Button {
                                if isManaging {
                                    pendingDelete = app
                                } else {
                                    activeApp = app
                                }
                            } label: {
                                VStack(spacing: 8) {
                                    ZStack(alignment: .topTrailing) {
                                        if let iconPath = app.iconFile,
                                           let image = UIImage(contentsOfFile: iconPath) {
                                            Image(uiImage: image)
                                                .resizable()
                                                .scaledToFill()
                                                .frame(width: 72, height: 72)
                                                .clipped()
                                                .cornerRadius(18)
                                        } else {
                                            Text(app.icon)
                                                .font(.system(size: 38))
                                                .frame(width: 72, height: 72)
                                                .background(Color(.secondarySystemBackground))
                                                .cornerRadius(18)
                                        }

                                        if isManaging {
                                            Image(systemName: "minus.circle.fill")
                                                .font(.system(size: 22))
                                                .foregroundColor(.red)
                                                .background(Circle().fill(Color.white).padding(2))
                                                .offset(x: 6, y: -6)
                                        } else if app.orientation == "landscape" {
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
                                Button(role: .destructive) {
                                    pendingDelete = app
                                } label: {
                                    Label(app.isBuiltIn ? "隐藏内置示例" : "删除此小程序", systemImage: "trash")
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
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        showStore = true
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "bag")
                            if storeManager.updateCount > 0 {
                                Text("\(min(storeManager.updateCount, 99))")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Color.red)
                                    .clipShape(Capsule())
                                    .offset(x: 9, y: -8)
                            }
                        }
                    }
                    .accessibilityLabel("大梦商店")
                    Button {
                        withAnimation { isManaging.toggle() }
                    } label: {
                        Text(isManaging ? "完成" : "管理")
                            .fontWeight(isManaging ? .semibold : .regular)
                    }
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
            .sheet(isPresented: $showStore) {
                StoreView(manager: storeManager, store: store)
            }
            .confirmationDialog(
                pendingDelete.map { $0.isBuiltIn ? "确定隐藏「\($0.name)」吗？" : "确定删除「\($0.name)」吗？" } ?? "",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button(pendingDelete?.isBuiltIn == true ? "隐藏（可恢复）" : "确认删除", role: .destructive) {
                    if let target = pendingDelete {
                        store.deleteApp(target)
                    }
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) {
                    pendingDelete = nil
                }
            }
            .confirmationDialog(
                pendingImport.map { "已存在相同 ID 的「\($0.existingApp.name)」，请选择处理方式：" } ?? "",
                isPresented: Binding(
                    get: { pendingImport != nil },
                    set: { if !$0 { cleanupConflict() } }
                ),
                titleVisibility: .visible
            ) {
                Button("覆盖更新（保留位置）") {
                    if let conflict = pendingImport {
                        resolveConflict(conflict, overwrite: true)
                    }
                }
                Button("作为新应用同时保留两个") {
                    if let conflict = pendingImport {
                        resolveConflict(conflict, overwrite: false)
                    }
                }
                Button("取消", role: .cancel) {
                    cleanupConflict()
                }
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
        .task {
            storeManager.attach(store)
            await storeManager.silentAutoCheckIfNeeded()
        }
        .onChange(of: store.apps) { _ in
            storeManager.refreshRows()
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let outcome = try store.importZip(from: url)
                if let conflict = outcome.conflict {
                    pendingImport = conflict
                } else if let imported = outcome.item {
                    alertMessage = "已成功导入「\(imported.name)」（\(imported.orientationLabel)）"
                }
            } catch {
                alertMessage = "导入失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            alertMessage = "选择文件失败：\(error.localizedDescription)"
        }
    }

    private func resolveConflict(_ conflict: PendingImport, overwrite: Bool) {
        let tempURL = conflict.tempZipURL
        pendingImport = nil
        do {
            let outcome = try store.importZip(
                from: tempURL,
                overwriteExistingId: overwrite ? conflict.existingApp.id : nil,
                forceKeepBoth: !overwrite
            )
            try? FileManager.default.removeItem(at: tempURL)
            if let imported = outcome.item {
                alertMessage = overwrite
                    ? "已更新「\(imported.name)」"
                    : "已作为新应用导入「\(imported.name)」（两个均保留）"
            }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            alertMessage = "操作失败：\(error.localizedDescription)"
        }
    }

    private func cleanupConflict() {
        if let conflict = pendingImport {
            try? FileManager.default.removeItem(at: conflict.tempZipURL)
        }
        pendingImport = nil
    }
}

private struct GuideSheetView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("如何添加 / 管理多个小程序")) {
                    Text("1. 点首页右上角 + 导入任意 .zip 小程序或小游戏。")
                    Text("2. 遇到相同 ID 会弹窗让你选择「覆盖更新」还是「保留两个」，绝不会偷偷删掉旧软件。")
                    Text("3. 点右上角「管理」可显示红色删除按钮，随时手动删除或隐藏。")
                    Text("4. 点右上角购物袋图标进入「大梦商店」：填好 catalog.json 地址后，可安装未装的小程序、更新已装的版本；首页「商店」按钮带红点即表示有更新。")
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

                Section(header: Text("原生能力 (window.DamengBox v1.5.0)")) {
                    Text("• 通用网络加速：连接复用、智能 Referer/UA、分片并发下载、本地缓存，所有小程序自动生效")
                    Text("• downloadFile(url 或 { url, referer, userAgent, headers }) — 下载并落盘，返回 file:// 路径")
                    Text("• onDownloadProgress(cb) / clearCache() — 下载进度与缓存清理")
                    Text("• saveVideoToPhotos(url 或 { url | filePath, headers, referer, userAgent })")
                    Text("• saveImageToPhotos(src 或 { source, headers })")
                    Text("• httpRequest({ url, method, headers, body, responseType, cacheTTL }) — 原生请求（无跨域限制）")
                    Text("• getClipboard() / copyText(text) — 剪贴板读写")
                    Text("• getDeviceInfo() / supports(name)")
                    Text("• setOrientation('landscape'|'portrait'|'auto')")
                    Text("• setCloseButtonVisible(bool) / toast(msg) / close()")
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
