import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Robust system file picker (copies the chosen file into the app's temp dir, no security scope needed).
/// Used instead of SwiftUI's `.fileImporter`, which is unreliable inside sheets on iOS 15/16.
struct FilePickerView: UIViewControllerRepresentable {
    /// Content types allowed in the picker. `.data` is included so files whose UTI is not
    /// recognized as zip (e.g. copied from third-party apps) are still selectable;
    /// the caller validates the archive afterwards.
    var contentTypes: [UTType] = [.zip, .data]
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: FilePickerView

        init(_ parent: FilePickerView) {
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

/// System share sheet (UIActivityViewController) hosted inside a SwiftUI sheet.
/// Lets the user save a backup zip to iCloud Drive / Files / other apps without folder bookmarks.
struct ShareSheetView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> ShareHostController {
        ShareHostController(items: items)
    }

    func updateUIViewController(_ uiViewController: ShareHostController, context: Context) {}
}

final class ShareHostController: UIViewController {
    private let items: [Any]
    private var didPresent = false

    init(items: [Any]) {
        self.items = items
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didPresent, !items.isEmpty else { return }
        didPresent = true
        let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = view
        activity.popoverPresentationController?.sourceRect = CGRect(
            x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1
        )
        activity.completionWithItemsHandler = { [weak self] _, _, _, _ in
            DispatchQueue.main.async {
                self?.dismiss(animated: true)
            }
        }
        present(activity, animated: true)
    }
}
