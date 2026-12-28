import Foundation
import SplatIO

struct SplatLoadResult {
    let points: [SplatPoint]
    let truncatedCount: Int
    let bounds: SplatBounds
}

enum SplatLoaderError: Error {
    case emptyScene
    case noGPU
}

enum SplatLoader {
    /// 描画上限。QL appex のメモリと応答性を守るための値で、超過分は
    /// 「⚠︎ N 個省略」としてオーバーレイ表示する (silent にしない)
    static let maxSplatCount = 4_000_000

    static func load(url: URL) async throws -> SplatLoadResult {
        // 失敗 (gzip 破損・ヘッダ不正・非対応バージョン) はリーダーがそのまま throw する (Fail Fast)
        let all = try await SplatFileReader.readAll(url)
        guard !all.isEmpty else { throw SplatLoaderError.emptyScene }
        let kept = all.count > maxSplatCount ? Array(all.prefix(maxSplatCount)) : all
        return SplatLoadResult(
            points: kept,
            truncatedCount: all.count - kept.count,
            bounds: SplatBounds(positions: kept.map(\.position))
        )
    }
}
