import SwiftUI

@main
struct SPZQuickLookApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 12) {
                Image(systemName: "sparkles.square.filled.on.square")
                    .font(.system(size: 48))
                    .foregroundStyle(.secondary)
                Text("SPZ Quick Look")
                    .font(.title2)
                Text("Finder で .spz を選んでスペースキーを押すとプレビューされます。\n.ply (3DGS) はこのアプリで開くと表示されます。")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            .padding(40)
            .frame(minWidth: 420, minHeight: 240)
        }
    }
}
