import Foundation
import libzstd
import simd
import spz
import SplatIO

/// SPZ バージョン 4 (平文ヘッダ + 属性ごとの ZSTD ストリーム) のリーダー。
/// 属性のエンコードは v3 と同じなので、展開後のデコードは spz-swift の PackedGaussians に任せる。
/// 仕様: https://github.com/nianticlabs/spz (v3.0.0 の README と src/cc/load-spz.cc)
enum SPZV4Reader {
    enum Error: Swift.Error, Equatable {
        case invalidHeader
        case unsupportedVersion(UInt32)
        case unsupportedSHDegree(UInt8)
        case invalidPointCount(UInt32)
        case invalidStreamTable
        case decompressionFailed
    }

    private static let magic = Data("NGSP".utf8)
    private static let headerSize = 32
    private static let tocEntrySize = 16
    /// spz-swift の v3 以前のリーダーと同じ上限。不正なヘッダによる巨大なメモリ確保を防ぐ
    private static let maxPointCount: UInt32 = 10_000_000
    /// SplatIO / MetalSplatter が扱える SH 次数の上限
    private static let maxRenderableSHDegree = 3

    /// v3 以前は全体が gzip なので、先頭が平文の "NGSP" なら v4 以降
    static func hasPlaintextHeader(_ url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: magic.count) == magic
    }

    static func readAll(_ data: Data) throws -> [SplatPoint] {
        let packed = try data.withUnsafeBytes { try readPacked($0) }
        // SPZ は RUB。SplatIO の他のリーダーと同じ RDF (PLY の慣習) に揃える
        let converter = coordinateConverter(from: .rub, to: .rdf)
        let shCount = shCoefficientCount(degree: Int(packed.shDegree))
        return (0..<packed.numPoints).map {
            splatPoint(packed.unpack($0, converter: converter), shCount: shCount)
        }
    }

    // MARK: - コンテナ

    private static func readPacked(_ file: UnsafeRawBufferPointer) throws -> PackedGaussians {
        guard file.count >= headerSize, file.prefix(magic.count).elementsEqual(magic) else {
            throw Error.invalidHeader
        }
        let version = uint32(file, at: 4)
        guard version == 4 else { throw Error.unsupportedVersion(version) }
        let pointCount = uint32(file, at: 8)
        guard (1...maxPointCount).contains(pointCount) else { throw Error.invalidPointCount(pointCount) }
        let shDegree = file[12]
        guard shDegree <= 4 else { throw Error.unsupportedSHDegree(shDegree) }
        let fractionalBits = file[13]
        guard fractionalBits <= 30 else { throw Error.invalidHeader }
        let flags = file[14]
        let streamCount = Int(file[15])
        let tocOffset = Int(uint32(file, at: 16)) // ヘッダとの間は拡張レコード。使わないので読み飛ばす

        let n = Int(pointCount)
        let shBytesPerPoint = shCoefficientCount(degree: Int(shDegree)) * 3
        // positions, alphas, colors, scales, rotations, sh の順。長さ 0 (SH 0 次) のストリームは存在しない
        let sizes = [n * 9, n, n * 3, n * 3, n * 4, n * shBytesPerPoint].filter { $0 > 0 }
        let ranges = try streamRanges(file, tocOffset: tocOffset, streamCount: streamCount, expectedSizes: sizes)
        let streams = try zip(ranges, sizes).map { range, size in
            try decompress(UnsafeRawBufferPointer(rebasing: file[range]), size: size)
        }

        var packed = PackedGaussians()
        packed.numPoints = Int32(pointCount)
        packed.fractionalBits = Int32(fractionalBits)
        packed.antialiased = flags & 0x1 != 0
        packed.usesQuaternionSmallestThree = true
        packed.positions = streams[0]
        packed.alphas = streams[1]
        packed.colors = streams[2]
        packed.scales = streams[3]
        packed.rotations = streams[4]

        let renderableDegree = min(Int(shDegree), maxRenderableSHDegree)
        packed.shDegree = Int32(renderableDegree)
        if streams.count > 5 {
            packed.sh = keepingPrefix(
                of: streams[5], stride: shBytesPerPoint,
                prefix: shCoefficientCount(degree: renderableDegree) * 3
            )
        }
        return packed
    }

    /// TOC を検証し、各圧縮ストリームのファイル内範囲を返す
    private static func streamRanges(
        _ file: UnsafeRawBufferPointer, tocOffset: Int, streamCount: Int, expectedSizes: [Int]
    ) throws -> [Range<Int>] {
        var offset = tocOffset + streamCount * tocEntrySize
        guard tocOffset >= headerSize, offset <= file.count, streamCount == expectedSizes.count else {
            throw Error.invalidStreamTable
        }
        var ranges: [Range<Int>] = []
        for (i, expectedSize) in expectedSizes.enumerated() {
            let entry = tocOffset + i * tocEntrySize
            let compressedSize = uint64(file, at: entry)
            guard uint64(file, at: entry + 8) == UInt64(expectedSize),
                  compressedSize <= UInt64(file.count - offset) else {
                throw Error.invalidStreamTable
            }
            ranges.append(offset..<(offset + Int(compressedSize)))
            offset += Int(compressedSize)
        }
        guard offset == file.count else { throw Error.invalidStreamTable }
        return ranges
    }

    private static func decompress(_ source: UnsafeRawBufferPointer, size: Int) throws -> [UInt8] {
        try [UInt8](unsafeUninitializedCapacity: size) { buffer, initializedCount in
            let written = ZSTD_decompress(buffer.baseAddress, size, source.baseAddress, source.count)
            guard ZSTD_isError(written) == 0, written == size else { throw Error.decompressionFailed }
            initializedCount = written
        }
    }

    /// stride バイトごとのレコードから先頭 prefix バイトだけを残す
    private static func keepingPrefix(of bytes: [UInt8], stride: Int, prefix: Int) -> [UInt8] {
        guard prefix < stride else { return bytes }
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count / stride * prefix)
        for start in Swift.stride(from: 0, to: bytes.count, by: stride) {
            result.append(contentsOf: bytes[start..<(start + prefix)])
        }
        return result
    }

    private static func uint32(_ file: UnsafeRawBufferPointer, at offset: Int) -> UInt32 {
        UInt32(littleEndian: file.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
    }

    private static func uint64(_ file: UnsafeRawBufferPointer, at offset: Int) -> UInt64 {
        UInt64(littleEndian: file.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
    }

    // MARK: - SplatPoint への変換

    /// DC を除いた SH 係数の数 (1 チャンネルあたり)
    private static func shCoefficientCount(degree: Int) -> Int {
        (degree + 1) * (degree + 1) - 1
    }

    /// SplatIO の SPZSceneReader と同じ対応付け (あちらは private で呼べない)
    private static func splatPoint(_ g: UnpackedGaussian, shCount: Int) -> SplatPoint {
        var sh = [g.color]
        sh.reserveCapacity(shCount + 1)
        for i in 0..<shCount {
            sh.append(SIMD3(g.shR[i], g.shG[i], g.shB[i]))
        }
        return SplatPoint(
            position: g.position,
            color: .sphericalHarmonicFloat(sh),
            opacity: .logitFloat(g.alpha),
            scale: .exponent(g.scale),
            rotation: simd_quatf(ix: g.rotation.x, iy: g.rotation.y, iz: g.rotation.z, r: g.rotation.w)
        )
    }
}
