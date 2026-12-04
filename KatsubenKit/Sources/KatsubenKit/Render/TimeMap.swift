import Foundation

/// 元の録画の時刻（素材時刻）と、トリム・カット・早送りを反映した時刻（出力時刻）の対応。
/// 字幕・ズーム・入力イベントはすべて素材時刻で持っているので、書き出しのときにこれで読み替える
public struct TimeMap: Equatable, Sendable {
    /// 残る区間 1 つ。rate が 1 より大きければ早送り
    public struct Piece: Equatable, Sendable {
        public var sourceStart: Double
        public var sourceEnd: Double
        public var rate: Double
        public var outputStart: Double

        public var outputEnd: Double { outputStart + (sourceEnd - sourceStart) / rate }
    }

    /// プレビューで、ある素材時刻から再生するときにやること
    public enum Playback: Equatable, Sendable {
        /// この速さで until まで再生する
        case play(rate: Double, until: Double)
        /// カットされた場所。to まで飛ぶ
        case skip(to: Double)
        /// 残る区間はもう無い
        case end
    }

    /// 残る区間。素材時刻の順
    public let pieces: [Piece]
    public let outputDuration: Double

    /// start...end がトリム後の範囲。edits はその中のカット・早送り（重なりは先にあるものを優先）
    public init(start: Double, end: Double, edits: [TimeEdit]) {
        var pieces: [Piece] = []
        var out = 0.0
        func add(_ a: Double, _ b: Double, _ rate: Double) {
            guard b - a > 1e-6 else { return }
            pieces.append(Piece(sourceStart: a, sourceEnd: b, rate: rate, outputStart: out))
            out += (b - a) / rate
        }
        var cursor = start
        for edit in edits.sorted(by: { $0.start < $1.start }) {
            let a = max(edit.start, cursor)
            let b = min(edit.end, end)
            guard b > a else { continue }
            add(cursor, a, 1)
            if edit.kind == .speed { add(a, b, min(max(edit.rate, 1), 32)) }
            cursor = b
        }
        add(cursor, end, 1)
        self.pieces = pieces
        outputDuration = out
    }

    /// 素材時刻 → 出力時刻。カットされた場所は、その直後の位置になる
    public func output(source t: Double) -> Double {
        for piece in pieces {
            if t < piece.sourceStart { return piece.outputStart }
            if t <= piece.sourceEnd { return piece.outputStart + (t - piece.sourceStart) / piece.rate }
        }
        return outputDuration
    }

    /// 出力時刻 → 素材時刻。区間の境目では、後ろの区間の先頭になる
    public func source(output t: Double) -> Double {
        for piece in pieces where t < piece.outputEnd {
            return piece.sourceStart + max(0, t - piece.outputStart) * piece.rate
        }
        return pieces.last?.sourceEnd ?? 0
    }

    /// 素材時刻の範囲を出力時刻にする。全部がカットされていれば nil
    public func outputRange(start: Double, end: Double) -> (start: Double, end: Double)? {
        let a = output(source: start)
        let b = output(source: end)
        return b - a > 0.01 ? (a, b) : nil
    }

    public func playback(at t: Double) -> Playback {
        let slack = 0.005
        for piece in pieces {
            if t < piece.sourceStart - slack { return .skip(to: piece.sourceStart) }
            if t < piece.sourceEnd - slack { return .play(rate: piece.rate, until: piece.sourceEnd) }
        }
        return .end
    }

    /// 区間の境目（素材時刻）。プレビューが速さを切り替える場所
    public var boundaries: [Double] {
        Array(Set(pieces.flatMap { [$0.sourceStart, $0.sourceEnd] })).sorted()
    }
}
