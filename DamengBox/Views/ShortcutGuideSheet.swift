import SwiftUI
import UIKit

/// Explains how to add a mini-app icon to the iPhone Home Screen via Shortcuts (deep link).
struct ShortcutGuideSheet: View {
    let app: MiniAppItem
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private var link: String {
        let encoded = app.id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? app.id
        return "damengbox://open?id=\(encoded)"
    }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("桌面链接（深链）")) {
                    Text(link)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                    Button(copied ? "已复制 ✓" : "复制链接") {
                        UIPasteboard.general.string = link
                        copied = true
                    }
                }

                Section(header: Text("添加到主屏幕步骤（用系统「快捷指令」）")) {
                    Text("1. 点上面「复制链接」。")
                    Text("2. 打开系统「快捷指令」App → 右上角 + 新建快捷指令。")
                    Text("3. 添加操作「打开 URL」（搜索 URL），把链接粘贴进去。")
                    Text("4. 顶部改名（比如「\(app.name)」），点图标可以选照片或 Emoji。")
                    Text("5. 点底部分享/详情 →「添加到主屏幕」→ 添加。")
                    Text("6. 桌面会出现独立图标，点开直接进入这个\(app.orientation == "landscape" ? "游戏" : "小程序")，数据与盒子里完全共用。")
                }
                .font(.subheadline)

                Section {
                    Button("打开快捷指令 App") {
                        if let url = URL(string: "shortcuts://"), UIApplication.shared.canOpenURL(url) {
                            UIApplication.shared.open(url)
                        }
                    }
                    Text("注意：图标和名称需要在快捷指令里自己选一次；每个小程序建一个快捷指令即可。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("添加到主屏幕")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
