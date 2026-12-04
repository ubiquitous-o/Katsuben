import Foundation

/// 元の録画の時刻（素材時刻）と、編集後のタイムラインの時刻（出力時刻）の対応。
/// 字幕・ズーム・入力イベントはすべて素材時刻で持っているので、表示と書き出しのときにこれで読み替える
public struct TimeMap: Equatable, Sendable {
    /// クリップ 1 つ。rate が 1 より大きければ速く、小さければ遅く再生する
    public struct Piece: Equatable, Sendable {
        public var sourceStart: Double
        public var sourceEnd: Double
        public var rate: Double
        public var outputStart: Double

        public var outputEnd: Double { outputStart + (sourceEnd - sourceStart) / rate }
    }

    /// クリップ。素材時刻の順で、出力時刻の順でもある。あいだに空白が入ることがある
    public let pieces: [Piece]
    /// タイムライン全体の長さ（空白を含む）
    public let outputDuration: Double

    public init(items: [TimelineItem]) {
        var pieces: [Piece] = []
        var out = 0.0
        for item in items {
            if item.isClip, item.sourceEnd - item.sourceStart > 1e-6 {
                pieces.append(Piece(sourceStart: item.sourceStart, sourceEnd: item.sourceEnd, rate: max(item.rate, 0.01), outputStart: out))
            }
            out += item.duration
        }
        self.pieces = pieces
        outputDuration = out
    }

    /// 素材時刻 → 出力時刻。クリップに入っていない場所は、その直後のクリップの先頭になる
    public func output(source t: Double) -> Double {
        for piece in pieces {
            if t < piece.sourceStart { return piece.outputStart }
            if t <= piece.sourceEnd { return piece.outputStart + (t - piece.sourceStart) / piece.rate }
        }
        return pieces.last?.outputEnd ?? 0
    }

    /// 素材時刻 → 出力時刻。その時刻がどのクリップにも入っていなければ nil
    public func visibleOutput(source t: Double) -> Double? {
        for piece in pieces where t >= piece.sourceStart && t <= piece.sourceEnd {
            return piece.outputStart + (t - piece.sourceStart) / piece.rate
        }
        return nil
    }

    /// 出力時刻 → 素材時刻。空白の中では nil（映すものが無い）
    public func visibleSource(output t: Double) -> Double? {
        for piece in pieces where t >= piece.outputStart - 1e-9 && t < piece.outputEnd {
            return piece.sourceStart + max(0, t - piece.outputStart) * piece.rate
        }
        // 最後のクリップの終わりちょうどは、そのクリップの最後のフレーム
        if let last = pieces.last, abs(t - last.outputEnd) < 1e-6, abs(t - outputDuration) < 1e-6 { return last.sourceEnd }
        return nil
    }

    /// 出力時刻 → 素材時刻。空白の中では、その直後のクリップの先頭になる
    public func source(output t: Double) -> Double {
        for piece in pieces where t < piece.outputEnd {
            return piece.sourceStart + max(0, t - piece.outputStart) * piece.rate
        }
        return pieces.last?.sourceEnd ?? 0
    }

    /// 素材時刻 t を含むクリップの再生速度。どのクリップにも入っていなければ nil
    public func rate(source t: Double) -> Double? {
        pieces.first { t >= $0.sourceStart && t <= $0.sourceEnd }?.rate
    }

    /// 素材時刻の範囲を出力時刻にする。全部が削除されていれば nil
    public func outputRange(start: Double, end: Double) -> (start: Double, end: Double)? {
        let a = output(source: start)
        let b = output(source: end)
        return b - a > 0.01 ? (a, b) : nil
    }
}
