import AVFoundation
import CoreMedia

/// Web カメラのプレビューと録画。映像は camera.mov へ書く。
public final class CameraRecorder: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    public let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "katsuben.camera-recorder")
    private let output = AVCaptureVideoDataOutput()
    private var currentInput: AVCaptureDeviceInput?

    // queue 上でのみ触る
    private var recordingURL: URL?
    private var writer: MovieWriter?
    private var writerFailed = false

    public private(set) var deviceID: String?

    public override init() {
        super.init()
    }

    /// 使うカメラを切り替える。nil で停止。
    public func select(deviceID: String?) {
        guard deviceID != self.deviceID || (deviceID != nil && !session.isRunning) else { return }
        self.deviceID = deviceID
        queue.async { [self] in
            session.beginConfiguration()
            if let currentInput { session.removeInput(currentInput) }
            currentInput = nil
            if let deviceID, let device = AVCaptureDevice(uniqueID: deviceID),
               let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
                session.addInput(input)
                currentInput = input
                if !session.outputs.contains(output) {
                    output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
                    output.alwaysDiscardsLateVideoFrames = true
                    output.setSampleBufferDelegate(self, queue: queue)
                    if session.canAddOutput(output) { session.addOutput(output) }
                }
            }
            session.commitConfiguration()
            if currentInput != nil {
                if !session.isRunning { session.startRunning() }
            } else if session.isRunning {
                session.stopRunning()
            }
        }
    }

    public func shutdown() {
        deviceID = nil
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func beginRecording(to url: URL) {
        queue.async { [self] in
            writer = nil
            writerFailed = false
            recordingURL = url
        }
    }

    /// 録画を閉じ、先頭フレームのホスト時刻を返す（1 フレームも無ければ nil）
    func endRecording() async -> CMTime? {
        let w: MovieWriter? = queue.sync {
            recordingURL = nil
            let w = writer
            writer = nil
            w?.close(endTime: nil)
            return w
        }
        guard let w else { return nil }
        await w.finishWriting()
        return w.error == nil ? w.firstPTS : nil
    }

    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let url = recordingURL, !writerFailed else { return }
        // セッションの時計からホスト時計へそろえる
        var buffer = sampleBuffer
        if let clock = session.synchronizationClock, clock != CMClockGetHostTimeClock() {
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let host = CMSyncConvertTime(pts, from: clock, to: CMClockGetHostTimeClock())
            var timing = CMSampleTimingInfo(duration: CMSampleBufferGetDuration(sampleBuffer), presentationTimeStamp: host, decodeTimeStamp: .invalid)
            var copy: CMSampleBuffer?
            CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sampleBuffer, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy)
            if let copy { buffer = copy }
        }
        if writer == nil {
            guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
            let w = CVPixelBufferGetWidth(pixels)
            let h = CVPixelBufferGetHeight(pixels)
            do {
                let mw = try MovieWriter(url: url, fileType: .mov, anchor: .video)
                mw.addVideo(width: w, height: h, codec: .h264, bitrate: max(3_000_000, w * h * 5), fps: 30)
                try mw.start()
                writer = mw
            } catch {
                writerFailed = true
                return
            }
        }
        writer?.appendVideo(buffer)
    }
}
