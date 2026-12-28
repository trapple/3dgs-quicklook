import Foundation
import libzstd
import simd
import SplatIO
import XCTest

final class SPZV4ReaderTests: XCTestCase {

    /// 2 点の v4 ファイルを組み立てる。SH の値は「係数番号 * 3 + チャンネル」
    private func makeFile(
        version: UInt32 = 4, points: UInt32 = 2, shDegree: UInt8 = 0, extensions: Data = Data()
    ) -> Data {
        let shBytes = (Int(shDegree) + 1) * (Int(shDegree) + 1) * 3 - 3
        // 24bit 固定小数 (fractionalBits = 12): 1.0 = 0x001000, -2.0 = 0xFFE000
        let position: [UInt8] = [0x00, 0x10, 0x00, 0x00, 0xE0, 0xFF, 0x00, 0x00, 0x00]
        // smallest three: 最大成分 w (index 3)、残りは 0
        let rotation: [UInt8] = [0, 0, 0, 0xC0]
        let perPoint: [[UInt8]] = [
            position, [128], [255, 0, 128], [160, 176, 144], rotation, (0..<shBytes).map { UInt8($0) },
        ]
        let streams = perPoint.filter { !$0.isEmpty }.map { $0 + $0 }
        let compressed = streams.map(compress)

        var file = Data("NGSP".utf8)
        append(version, to: &file)
        append(points, to: &file)
        file.append(contentsOf: [shDegree, 12, extensions.isEmpty ? 0 : 2, UInt8(streams.count)])
        append(UInt32(32 + extensions.count), to: &file)
        file.append(Data(count: 12))
        file.append(extensions)
        for (raw, packed) in zip(streams, compressed) {
            append(UInt64(packed.count), to: &file)
            append(UInt64(raw.count), to: &file)
        }
        compressed.forEach { file.append(contentsOf: $0) }
        return file
    }

    private func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    private func compress(_ bytes: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: ZSTD_compressBound(bytes.count))
        let size = ZSTD_compress(&out, out.count, bytes, bytes.count, 3)
        XCTAssertEqual(ZSTD_isError(size), 0)
        return Array(out.prefix(size))
    }

    private func assertThrows(_ data: Data, _ expected: SPZV4Reader.Error, line: UInt = #line) {
        XCTAssertThrowsError(try SPZV4Reader.readAll(data), line: line) {
            XCTAssertEqual($0 as? SPZV4Reader.Error, expected, line: line)
        }
    }

    func testDecodesAttributesInRDF() throws {
        let points = try SPZV4Reader.readAll(makeFile())
        XCTAssertEqual(points.count, 2)
        let p = points[1]
        XCTAssertEqual(p.position, SIMD3<Float>(1, 2, 0)) // RUB → RDF で y が反転
        XCTAssertEqual(p.scale.asExponent, SIMD3<Float>(0, 1, -1))
        XCTAssertEqual(p.rotation.real, 1, accuracy: 1e-6)
        XCTAssertEqual(p.opacity.asLogitFloat, log(Float(128) / 127), accuracy: 1e-5)
        XCTAssertEqual(p.color.sh0.x, 0.5 / 0.15, accuracy: 1e-5)
        XCTAssertEqual(p.color.shDegree, .sh0)
    }

    func testDegree4IsTruncatedToDegree3() throws {
        let points = try SPZV4Reader.readAll(makeFile(shDegree: 4))
        for p in points {
            let sh = p.color.asSphericalHarmonicFloat
            XCTAssertEqual(sh.count, 16)
            // 2 点目も 1 点目と同じ = 切り詰めで点の境界がずれていない
            for i in 0..<15 {
                XCTAssertEqual(abs(sh[i + 1].x), abs((Float(i * 3) - 128) / 128), accuracy: 1e-6)
            }
        }
    }

    func testSkipsExtensionRecords() throws {
        let file = makeFile(shDegree: 1, extensions: Data([1, 0, 0x34, 0x12, 3, 0, 0, 0, 9, 9, 9]))
        XCTAssertEqual(try SPZV4Reader.readAll(file).count, 2)
    }

    func testRejectsInvalidFiles() {
        let valid = makeFile(shDegree: 1)
        assertThrows(valid.prefix(20), .invalidHeader)
        assertThrows(makeFile(version: 5), .unsupportedVersion(5))
        assertThrows(makeFile(points: 0), .invalidPointCount(0))
        assertThrows(makeFile(points: .max), .invalidPointCount(.max))
        assertThrows(makeFile(points: 3), .invalidStreamTable) // TOC のサイズと矛盾
        assertThrows(valid.dropLast(), .invalidStreamTable)

        var hugeStream = valid
        hugeStream.replaceSubrange(32..<40, with: Data(repeating: 0xFF, count: 8))
        assertThrows(hugeStream, .invalidStreamTable)

        var corrupted = valid
        let firstStream = 32 + 6 * 16
        corrupted.replaceSubrange(firstStream..<(firstStream + 4), with: Data(count: 4))
        assertThrows(corrupted, .decompressionFailed)
    }

    func testFileReaderDispatchesByMagic() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).spz")
        defer { try? FileManager.default.removeItem(at: url) }
        try makeFile(shDegree: 2).write(to: url)
        let points = try await SplatFileReader.readAll(url)
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points[0].color.shDegree, .sh2)
    }
}
