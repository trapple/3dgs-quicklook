import Cocoa
import OSLog
import QuickLookUI

class PreviewViewController: NSViewController, QLPreviewingController {

    private static let logger = Logger(subsystem: "jp.trapple.SPZQuickLook", category: "preview")

    private var eventMonitors: [Any] = []
    private weak var splatView: SplatMetalView?

    override func loadView() {
        view = NSView()
        // QL ホスト内では SwiftUI ジェスチャにピンチ/スクロールが配送されない
        // (glb-quicklook の知見) ため、AppKit のイベントモニタで直接拾ってズームする
        eventMonitors.append(NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
            guard let self, event.window === self.view.window else { return event }
            self.splatView?.zoom(magnificationDelta: event.magnification)
            return event
        } as Any)
        eventMonitors.append(NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, event.window === self.view.window else { return event }
            // qlmanage ホストは横 delta を奪い dx=0 で届くが、横スクロールの経路自体は残す
            self.splatView?.handleScroll(event)
            return event
        } as Any)
    }

    deinit {
        for monitor in eventMonitors {
            NSEvent.removeMonitor(monitor)
        }
    }

    func preparePreviewOfFile(at url: URL) async throws {
        do {
            let result = try await SplatLoader.load(url: url)
            let splatView = try await SplatMetalView.make(showing: result)
            splatView.embed(in: view)
            self.splatView = splatView
            Self.logger.info("preview ready: \(url.lastPathComponent, privacy: .public) points=\(result.points.count, privacy: .public)")
        } catch {
            // そのまま throw し、Quick Look 標準フォールバックに任せる (Fail Fast)
            Self.logger.error("preview failed for \(url.lastPathComponent, privacy: .public): \(error, privacy: .public)")
            throw error
        }
    }
}
