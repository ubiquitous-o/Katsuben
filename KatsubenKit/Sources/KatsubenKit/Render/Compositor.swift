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
    /// true なら、合成の時刻はカット・早送りを反映した後の時刻（書き出し）。
    /// false なら元の録画の時刻（編集画面のプレビュー）
    let usesOutputTime: Bool

    init(timeRange: CMTimeRange, screenTrackID: CMPersistentTrackID, cameraTrackID: CMPersistentTrackID?, box: RenderStateBox, usesOutputTime: Bool = false) {
        self.usesOutputTime = usesOutputTime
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
            // 字幕・ズーム・入力イベントは元の録画の時刻で持っている
            let seconds = request.compositionTime.seconds
            let time = instruction.usesOutputTime ? state.timeMap.source(output: seconds) : seconds
            let image = renderer.render(screen: screen, camera: camera, time: time, state: state, canvas: size)
            Self.context.render(image, to: output, bounds: CGRect(origin: .zero, size: size), colorSpace: Self.outputColorSpace)
            request.finish(withComposedVideoFrame: output)
        }
    }

    func cancelAllPendingVideoCompositionRequests() {}
}
