import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins

/// カメラ映像の中で、人物がふだん映っている範囲を調べる。
/// 切り抜きワイプは、映像の枠ではなくこの範囲を基準に置く。
/// フレームごとの範囲をそのまま使うと人物が動くたびにワイプが揺れるので、録画全体から 1 つに決める
public enum PersonBoxAnalyzer {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let gridWidth = 192
    private static let gridHeight = 108

    /// 映像 1 枚の中で人物が映っている範囲。人物がいなければ nil
    static func box(in image: CIImage) -> PersonBox? {
        let filter = CIFilter.personSegmentation()
        filter.inputImage = image
        filter.qualityLevel = 1
        guard let mask = filter.outputImage, !mask.extent.isEmpty, !mask.extent.isInfinite else { return nil }
        let w = gridWidth, h = gridHeight
        let e = mask.extent
        let scaled = mask
            .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(w) / e.width, y: CGFloat(h) / e.height))
        var data = [UInt8](repeating: 0, count: w * h * 4)
        context.render(scaled, toBitmap: &data, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: nil)

        // 列・行ごとに人物の画素を数える。少しだけ光った列や行（誤判定の点）は範囲に入れない
        var columns = [Int](repeating: 0, count: w)
        var rows = [Int](repeating: 0, count: h)
        var total = 0
        for y in 0..<h {
            for x in 0..<w where data[(y * w + x) * 4] > 127 {
                columns[x] += 1
                rows[y] += 1
                total += 1
            }
        }
        guard total > w * h / 200 else { return nil }
        let columnFloor = max(2, h * 3 / 100)
        let rowFloor = max(2, w * 3 / 100)
        guard let left = columns.firstIndex(where: { $0 >= columnFloor }),
              let right = columns.lastIndex(where: { $0 >= columnFloor }),
              let top = rows.firstIndex(where: { $0 >= rowFloor }),
              let bottom = rows.lastIndex(where: { $0 >= rowFloor }) else { return nil }
        return PersonBox(
            x: Double(left) / Double(w), y: Double(top) / Double(h),
            width: Double(right - left + 1) / Double(w), height: Double(bottom - top + 1) / Double(h)
        )
    }

    /// 何枚かの範囲から、ふだんの範囲を決める。
    /// たまに大きく動いたフレームに引っぱられないよう、端から 1 割を捨てた位置を使う
    static func typical(_ boxes: [PersonBox]) -> PersonBox? {
        guard !boxes.isEmpty else { return nil }
        func pick(_ values: [Double], _ fraction: Double) -> Double {
            let sorted = values.sorted()
            return sorted[Int((Double(sorted.count - 1) * fraction).rounded())]
        }
        let left = pick(boxes.map(\.x), 0.1)
        let right = pick(boxes.map { $0.x + $0.width }, 0.9)
        let top = pick(boxes.map(\.y), 0.1)
        let bottom = pick(boxes.map { $0.y + $0.height }, 0.9)
        guard right - left > 0.05, bottom - top > 0.05 else { return nil }
        return PersonBox(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// カメラ映像を等間隔に何枚か見て、人物がふだん映っている範囲を返す。見つからなければ nil
    public static func analyze(cameraURL: URL, samples: Int = 24) async -> PersonBox? {
        let asset = AVURLAsset(url: cameraURL)
        guard let duration = try? await asset.load(.duration).seconds, duration > 0 else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        let count = max(3, min(samples, Int(duration / 0.25) + 1))
        var boxes: [PersonBox] = []
        for i in 0..<count {
            if Task.isCancelled { return nil }
            let t = duration * (Double(i) + 0.5) / Double(count)
            guard let frame = try? await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)).image else { continue }
            if let found = box(in: CIImage(cgImage: frame)) { boxes.append(found) }
        }
        return typical(boxes)
    }
}
