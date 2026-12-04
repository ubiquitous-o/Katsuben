import Foundation

/// 3D モデルのファイル（GLB 形式の入れ物。VRM もこの形）の、詰め物の不足を直す。
///
/// GLB は、中身（JSON とバイナリ）を「チャンク」に分けて入れる。決まりでは、各チャンクの長さは 4 の倍数で、
/// 足りない分は詰め物で埋める。ところが、詰め物を入れずに書き出すソフトがあり、そのファイルを VRMKit は読まない。
/// 中身は壊れていないので、詰め物を足して、決まりどおりの形に直してから渡す
enum GLBRepair {
    /// 「glTF」の 4 文字
    private static let magic: UInt32 = 0x4654_6C67
    private static let jsonChunk: UInt32 = 0x4E4F_534A
    private static let headerLength = 12
    private static let chunkHeaderLength = 8

    /// 各チャンクの長さを 4 の倍数にそろえたデータを返す。
    /// 直すところが無いとき、GLB ではないとき、チャンクがファイルからはみ出しているときは、そのまま返す
    /// （はみ出しているファイルは直せない。読み込みの側がエラーにする）
    static func aligned(_ data: Data) -> Data {
        guard data.count >= headerLength, uint32(data, at: 0) == magic else { return data }
        var chunks: [(type: UInt32, body: Range<Int>)] = []
        var position = headerLength
        var needsRepair = false
        while data.count - position >= chunkHeaderLength {
            let length = Int(uint32(data, at: position))
            let type = uint32(data, at: position + 4)
            let start = position + chunkHeaderLength
            guard length <= data.count - start else { return data }
            if !length.isMultiple(of: 4) { needsRepair = true }
            chunks.append((type, start..<(start + length)))
            position = start + length
        }
        // チャンクの並びがファイルの終わりと合わないものは、触らない
        guard needsRepair, position == data.count else { return data }

        var body = Data()
        for chunk in chunks {
            let padding = (4 - chunk.body.count % 4) % 4
            // 4 GB に近いチャンクは、詰め物を足すと長さを書けない。直さずに返す
            guard let padded = UInt32(exactly: chunk.body.count + padding) else { return data }
            append(padded, to: &body)
            append(chunk.type, to: &body)
            body.append(data.subdata(in: (data.startIndex + chunk.body.lowerBound)..<(data.startIndex + chunk.body.upperBound)))
            // 決まりの詰め物は、JSON が空白、それ以外が 0
            body.append(Data(repeating: chunk.type == jsonChunk ? 0x20 : 0x00, count: padding))
        }
        guard let total = UInt32(exactly: headerLength + body.count) else { return data }
        var result = Data()
        result.reserveCapacity(headerLength + body.count)
        append(magic, to: &result)
        append(uint32(data, at: 4), to: &result)
        append(total, to: &result)
        result.append(body)
        return result
    }

    private static func uint32(_ data: Data, at offset: Int) -> UInt32 {
        data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }.littleEndian
    }

    private static func append(_ value: UInt32, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}
