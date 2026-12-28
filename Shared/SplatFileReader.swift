import Foundation
import SplatIO

/// 3DGS ファイル読み込みの窓口。SplatIO が読めない SPZ v4 だけ自前のリーダーに振り分ける
enum SplatFileReader {
    static func readAll(_ url: URL) async throws -> [SplatPoint] {
        if try SPZV4Reader.hasPlaintextHeader(url) {
            return try SPZV4Reader.readAll(Data(contentsOf: url, options: .mappedIfSafe))
        }
        return try await AutodetectSceneReader(url).readAll()
    }
}
