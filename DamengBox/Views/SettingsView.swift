import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var backupManager: BackupManager
    @ObservedObject var store: MiniAppStore
    @Environment(\.dismiss) private var dismiss

    @AppStorage(AppSettingKeys.threeFingerExit) private var threeFingerExit: Bool = true
    @AppStorage(AppSettingKeys.backupIntervalDays) private var backupIntervalDays: Int = 2
    @AppStorage(AppSettingKeys.autoBackupMode) private var autoBackupMode: String = "data"

    @State private var showFolderPicker = false
    @State private var showImportPicker = false
    @State private var pendingRestore: BackupFileItem?
    @State private var pendingRestoreURL: URL?
    @State private var alertMessage: String?

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("操作"),
                        footer: Text("关闭三指返回后，隐藏了右上角关闭按钮的小程序会自动显示 ✕，避免进得去出不来。")) {
                    Toggle("三指轻点屏幕返回首页", isOn: $threeFingerExit)
                        .onChange(of: threeFingerExit) { _ in
                            MiniAppWebViewPool.shared.applyThreeFingerSetting()
                        }
                }

                Section(header: Text("备份文件夹"),
                        footer: Text("建议选 iCloud 云盘或「文件」里的其它文件夹；不要选「我的 iPhone → 大梦软件盒」里的目录（那属于 App 沙盒，卸载会一起删）。")) {
                    HStack {
                        Text("当前位置")
                        Spacer()
                        Text(backupManager.folderDisplayName)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Button("选择备份文件夹…") {
                        showFolderPicker = true
                    }
                    if AppSettings.backupFolderBookmark != nil {
                        Button("恢复默认（App 内 Backups）") {
                            backupManager.clearBackupFolder()
                        }
                        .foregroundColor(.orange)
                    }
                }

                Section(header: Text("自动备份"),
                        footer: Text("iOS 不能后台准点执行：每次打开盒子/回到前台时检查，距上次超过所选间隔就自动备份；只保留最近 5 份。")) {
                    Picker("备份间隔", selection: $backupIntervalDays) {
                        Text("关闭").tag(0)
                        Text("每天").tag(1)
                        Text("每 2 天").tag(2)
                        Text("每 3 天").tag(3)
                    }
                    Picker("自动备份内容", selection: $autoBackupMode) {
                        Text("仅数据（存档 + 设置，轻量）").tag("data")
                        Text("完整（含小程序文件）").tag("full")
                    }
                    if let last = AppSettings.lastBackupAt {
                        HStack {
                            Text("上次备份")
                            Spacer()
                            Text(last.formatted(date: .abbreviated, time: .shortened))
                                .foregroundColor(.secondary)
                        }
                    }
                    Button("立即备份（仅数据）") {
                        Task { await backupManager.createBackup(apps: store.apps, mode: "data") }
                    }
                    .disabled(backupManager.isBusy)
                    Button("立即备份（完整）") {
                        Task { await backupManager.createBackup(apps: store.apps, mode: "full") }
                    }
                    .disabled(backupManager.isBusy)
                }

                if backupManager.isBusy || backupManager.statusText != nil || backupManager.errorText != nil {
                    Section {
                        if backupManager.isBusy {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text(backupManager.statusText ?? "处理中…")
                                    .font(.footnote)
                            }
                        } else if let error = backupManager.errorText {
                            Text(error).font(.footnote).foregroundColor(.red)
                        } else if let status = backupManager.statusText {
                            Text(status).font(.footnote).foregroundColor(.secondary)
                        }
                    }
                }

                Section(header: HStack {
                    Text("恢复备份")
                    Spacer()
                    Button("刷新") { backupManager.refreshBackups() }
                        .font(.caption)
                        .buttonStyle(.borderless)
                }, footer: Text("换签名/卸载前请先备份，并确认备份文件夹在 iCloud 云盘或「文件」里。重装盒子后在设置里重新「选择备份文件夹」指向同一个文件夹，再点这里的备份恢复；恢复后请完全退出盒子再重开。")) {
                    Button("从文件选择备份（.zip）…") {
                        showImportPicker = true
                    }
                    if backupManager.backups.isEmpty {
                        Text("当前备份文件夹里还没有备份文件")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(backupManager.backups) { item in
                            Button {
                                pendingRestore = item
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.fileName)
                                            .font(.footnote)
                                            .lineLimit(1)
                                        Text("\(item.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(item.mode == "full" ? "完整" : "仅数据") · \(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.counterclockwise.circle")
                                        .foregroundColor(.blue)
                                }
                            }
                            .foregroundColor(.primary)
                        }
                    }
                }

                Section {
                    Text("提示：备份会打包已装小程序（完整模式）、原生 storage（MiniAppData）、各小程序 localStorage 快照和设置；下载缓存 .cache 不打包。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                backupManager.refreshBackups()
            }
            .sheet(isPresented: $showFolderPicker) {
                FolderPickerView(
                    onPick: { url in
                        showFolderPicker = false
                        backupManager.setBackupFolder(url)
                    },
                    onCancel: {
                        showFolderPicker = false
                    }
                )
            }
            .fileImporter(
                isPresented: $showImportPicker,
                allowedContentTypes: [.zip],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    pendingRestoreURL = urls.first
                case .failure(let error):
                    alertMessage = "选择备份失败：\(error.localizedDescription)"
                }
            }
            .confirmationDialog(
                pendingRestore.map { "从「\($0.fileName)」恢复？" } ?? "从所选文件恢复？",
                isPresented: Binding(
                    get: { pendingRestore != nil || pendingRestoreURL != nil },
                    set: { if !$0 { pendingRestore = nil; pendingRestoreURL = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("恢复（合并到现有应用）") {
                    let url = pendingRestore?.url ?? pendingRestoreURL
                    pendingRestore = nil
                    pendingRestoreURL = nil
                    if let url = url {
                        Task { await backupManager.restore(from: url, into: store) }
                    }
                }
                Button("取消", role: .cancel) {
                    pendingRestore = nil
                    pendingRestoreURL = nil
                }
            } message: {
                Text("会恢复备份里的小程序文件、存档数据和盒子设置；不会删除当前已装但备份里没有的小程序。")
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
    }
}

// MARK: - System folder picker

struct FolderPickerView: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: FolderPickerView

        init(_ parent: FolderPickerView) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first {
                parent.onPick(url)
            } else {
                parent.onCancel()
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}
