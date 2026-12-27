import SwiftUI
import UIKit

struct StoreView: View {
    @ObservedObject var manager: StoreManager
    @ObservedObject var store: MiniAppStore
    @Environment(\.dismiss) private var dismiss
    @State private var urlDraft: String = ""

    private var updates: [StoreRow] {
        manager.rows.filter { $0.status == .updateAvailable }
    }

    private var installedRows: [StoreRow] {
        manager.rows.filter { $0.status == .installedLatest || $0.status == .localNewer || $0.status == .builtInOnly }
    }

    private var newRows: [StoreRow] {
        manager.rows.filter { $0.status == .notInstalled }
    }

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("商店地址（catalog.json 网址）")) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("https://your-site.example/catalog.json", text: $urlDraft)
                            .font(.system(.footnote, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .keyboardType(.URL)
                        HStack(spacing: 10) {
                            Button("粘贴") {
                                if let text = UIPasteboard.general.string, !text.isEmpty {
                                    urlDraft = text.trimmingCharacters(in: .whitespacesAndNewlines)
                                }
                            }
                            .buttonStyle(.bordered)
                            Button("保存并刷新") {
                                manager.saveCatalogURL(urlDraft)
                                urlDraft = manager.catalogURLString
                                Task { await manager.loadCatalog(showErrors: true) }
                            }
                            .buttonStyle(.borderedProminent)
                            Spacer()
                            if manager.isLoading {
                                ProgressView()
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                if let error = manager.lastError {
                    Section {
                        Text(error)
                            .font(.footnote)
                            .foregroundColor(.red)
                    }
                }

                if let message = manager.statusMessage {
                    Section {
                        Text(message)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }

                if manager.rows.isEmpty {
                    Section {
                        Text(manager.hasCatalogURL
                             ? "还没有目录数据，点右上角刷新或上面的「保存并刷新」。"
                             : "填写商店地址后即可获取应用与更新列表。")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                } else {
                    if !updates.isEmpty {
                        Section(header: HStack {
                            Text("可更新（\(updates.count)）")
                            Spacer()
                            Button("全部更新") {
                                Task { await manager.updateAll() }
                            }
                            .font(.caption)
                            .buttonStyle(.borderless)
                            .disabled(!manager.busyIds.isEmpty)
                        }) {
                            ForEach(updates) { row in
                                StoreRowView(row: row, manager: manager)
                            }
                        }
                    }

                    if !newRows.isEmpty {
                        Section(header: Text("可安装（\(newRows.count)）")) {
                            ForEach(newRows) { row in
                                StoreRowView(row: row, manager: manager)
                            }
                        }
                    }

                    if !installedRows.isEmpty {
                        Section(header: Text("已安装")) {
                            ForEach(installedRows) { row in
                                StoreRowView(row: row, manager: manager)
                            }
                        }
                    }
                }

                Section {
                    Text("更新会覆盖同 ID 的已安装版本并保留本地数据；删除仍在首页「管理」里操作。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("大梦商店")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        manager.saveCatalogURL(urlDraft)
                        Task { await manager.loadCatalog(showErrors: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(manager.isLoading || !manager.hasCatalogURL)
                }
            }
            .onAppear {
                urlDraft = manager.catalogURLString
                manager.attach(store)
                if manager.rows.isEmpty && manager.hasCatalogURL {
                    Task { await manager.loadCatalog(showErrors: true) }
                }
            }
        }
    }
}

private struct StoreRowView: View {
    let row: StoreRow
    @ObservedObject var manager: StoreManager

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(row.entry.displayIcon)
                .font(.system(size: 30))
                .frame(width: 44, height: 44)
                .background(Color(.secondarySystemBackground))
                .cornerRadius(10)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(row.entry.displayName)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                    Text(row.entry.displayVersion)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                if let desc = row.entry.description, !desc.isEmpty {
                    Text(desc)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                statusLine
            }

            Spacer(minLength: 4)
            actionButton
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var statusLine: some View {
        switch row.status {
        case .updateAvailable:
            Text("已安装 \(row.installedVersion ?? "-") → 可更新到 \(row.entry.displayVersion)")
                .font(.caption2)
                .foregroundColor(.blue)
        case .installedLatest:
            Text("已安装 \(row.installedVersion ?? "-") · 最新")
                .font(.caption2)
                .foregroundColor(.secondary)
        case .localNewer:
            Text("本地版本 \(row.installedVersion ?? "-") 较新，不降级")
                .font(.caption2)
                .foregroundColor(.orange)
        case .builtInOnly:
            Text("内置应用，随外壳版本更新")
                .font(.caption2)
                .foregroundColor(.secondary)
        case .notInstalled:
            Text(row.entry.category.map { "未安装 · \($0)" } ?? "未安装")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    @ViewBuilder private var actionButton: some View {
        if manager.busyIds.contains(row.entry.id) {
            ProgressView()
                .frame(width: 48)
        } else {
            switch row.status {
            case .updateAvailable:
                Button("更新") {
                    Task { await manager.install(row.entry, overwrite: true) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!manager.busyIds.isEmpty)
            case .notInstalled:
                Button("安装") {
                    Task { await manager.install(row.entry, overwrite: false) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!manager.busyIds.isEmpty)
            default:
                EmptyView()
            }
        }
    }
}
