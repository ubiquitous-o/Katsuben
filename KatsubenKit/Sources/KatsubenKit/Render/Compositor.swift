import AVFoundation
import CoreImage
import CoreVideo

/// 合成の指示。どのトラックが画面 / カメラかと、描画設定の入れ物を運ぶ
final class KatsubenInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid

    let screenTrackID: CMPersistentTrackID
    let cameraTrackID: CMPersistentTrackID?
    let box: RenderStateBox
    init(timeRange: CMTimeRange, screenTrackID: CMPersistentTrackID, cameraTrackID: CMPersistentTrackID?, box: RenderStateBox) {
        self.timeRange = timeRange
        self.screenTrackID = screenTrackID
        self.cameraTrackID = cameraTrackID
        self.box = box
        var ids: [NSValue] = [NSNumber(value: screenTrackID)]
        if let cameraTrackID { ids.append(NSNumber(value: cameraTrackID)) }
        requiredSourceTrackIDs = ids
    }
}

/// AVFoundation から各フレームごとに呼ばれ、FrameRenderer の結果を返す
final class KatsubenCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    static let context: CIContext = {
        CIContext(options: [
            .cacheIntermediates: false,
            .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
        ])
    }()

    private static let outputColorSpace = CGColorSpace(name: CGColorSpace.itur_709)!

    private let queue = DispatchQueue(label: "katsuben.compositor")
    private let renderer = FrameRenderer()

    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferMetalCompatibilityKey as String: true,
    ]

    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferMetalCompatibilityKey as String: true,
    ]

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async { [self] in
            guard let instruction = request.videoCompositionInstruction as? KatsubenInstruction,
                  let output = request.renderContext.newPixelBuffer()
            else {
                request.finish(with: NSError(domain: "Katsuben", code: 10, userInfo: [NSLocalizedDescriptionKey: L("合成の準備に失敗しました。", "Could not prepare compositing.")]))
                return
            }
            let screen = request.sourceFrame(byTrackID: instruction.screenTrackID).map { CIImage(cvPixelBuffer: $0) }
            let camera = instruction.cameraTrackID
                .flatMap { request.sourceFrame(byTrackID: $0) }
                .map { CIImage(cvPixelBuffer: $0) }
            let size = request.renderContext.size
            let state = instruction.box.state
            // 合成の時刻は編集後の時刻。字幕・ズーム・入力イベントは元の録画の時刻で持っているので読み替える。
            // 空白の中では何も映さない（黒）
            let image: CIImage
            if let time = state.timeMap.visibleSource(output: request.compositionTime.seconds) {
                image = renderer.render(screen: screen, camera: camera, time: time, state: state, canvas: size)
            } else {
                image = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
            }
            Self.context.render(image, to: output, bounds: CGRect(origin: .zero, size: size), colorSpace: Self.outputColorSpace)
            request.finish(withComposedVideoFrame: output)
        }
    }

    func cancelAllPendingVideoCompositionRequests() {}
}
