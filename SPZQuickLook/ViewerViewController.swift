import Cocoa
import OSLog

/// 単体ビューア (ダブルクリックで開いた .ply/.spz を表示)。
/// QL 拡張と同じ Shared のビューア部品を使う。ウィンドウを先に出し、ロードは非同期
final class ViewerViewController: NSViewController {

    private static let logger = Logger(subsystem: "jp.trapple.SPZQuickLook", category: "viewer")

    private let url: URL
    private let statusLabel = NSTextField(labelWithString: "読み込み中…")

    init(url: URL) {
        self.url = url
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
        view.wantsLayer = true
        view.layer?.backgroundColor = SplatMetalView.darkBackgroundColor

        statusLabel.textColor = .white
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Task { await load() }
    }

    private func load() async {
        do {
            let splatView = try await SplatMetalView.make(showing: SplatLoader.load(url: url))
            splatView.handlesScrollEventsDirectly = true
            splatView.embed(in: view)
            statusLabel.removeFromSuperview()
        } catch SplatLoaderError.noGPU {
            statusLabel.stringValue = "Metal が利用できません"
        } catch {
            // Fail Fast: 理由を明示して画面に出す (silent にしない)
            Self.logger.error("viewer load failed for \(self.url.lastPathComponent, privacy: .public): \(error, privacy: .public)")
            statusLabel.stringValue = "読み込みに失敗しました: \(error.localizedDescription)\n(3DGS ではない .ply の可能性があります)"
        }
    }
}
