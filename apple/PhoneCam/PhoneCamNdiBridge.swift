import AVFoundation
import CoreGraphics
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// NDI 송출·수신. 제어 TCP·Host·BLE Write와 스레드·소켓 공유 금지.
/// soft/hard ° 추측 없음. 실기 눈확인 전 「된다」 금지.
@MainActor
final class PhoneCamNdiBridge: ObservableObject {
    @Published private(set) var sourceName: String
    @Published private(set) var sending = false
    @Published private(set) var receiving = false
    @Published private(set) var note = "NDI 준비"
    @Published private(set) var resolutionText: String? = nil
    @Published private(set) var fpsText: String? = nil
    @Published private(set) var previewImage: CGImage? = nil
    @Published private(set) var sdkLinked = false

    static let isolationNote = "NDI≠control/Heartbeat/BLE Write · queue/socket 분리"
    static let queueLabel = PhoneCamProto.ndiQueueLabel
    static let appDisplayName = "NDI Mobile Camera"
    static let sourcePrefix = "RoninPhoneCam"

    private let engine: PhoneCamNdiEngine

    init(deviceId: String) {
        sourceName = "\(Self.sourcePrefix)-\(deviceId)"
        engine = PhoneCamNdiEngine(sourceName: "\(Self.sourcePrefix)-\(deviceId)")
        sdkLinked = PhoneCamNdi_isAvailable()
        if sdkLinked {
            note = "NDI SDK 링크됨 · \(sourceName) · \(Self.isolationNote)"
        } else {
            note = "NDI SDK 미링크 · Vendor/NDI 설치 후 빌드 · \(Self.isolationNote)"
        }
        engine.onUI = { [weak self] snap in
            Task { @MainActor in
                guard let self else { return }
                self.sending = snap.sending
                self.receiving = snap.receiving
                self.note = snap.note
                self.resolutionText = snap.resolution
                self.fpsText = snap.fps
                if let img = snap.preview { self.previewImage = img }
                self.sdkLinked = snap.sdkLinked
            }
        }
    }

    func startSending() {
        engine.startSending()
    }

    /// 예전 API 자리 → 송출.
    func startPlaceholder() {
        startSending()
    }

    func startReceiving(nameHint: String? = nil) {
        engine.startReceiving(nameHint: nameHint)
    }

    func stop() {
        engine.stopAll()
        sending = false
        receiving = false
        resolutionText = nil
        fpsText = nil
        previewImage = nil
        note = "NDI 중지 · 제어/BLE 소켓과 무관"
    }
}

// MARK: - NDI 전용 엔진 (제어 큐와 분리)

private struct PhoneCamNdiUISnapshot {
    var sending = false
    var receiving = false
    var note = ""
    var resolution: String?
    var fps: String?
    var preview: CGImage?
    var sdkLinked = false
}

private final class PhoneCamNdiEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label: PhoneCamProto.ndiQueueLabel, qos: .userInitiated)
    var onUI: ((PhoneCamNdiUISnapshot) -> Void)?

    private let sourceName: String
    private var sendRef: PhoneCamNdiSendRef?
    private var recvRef: PhoneCamNdiRecvRef?
    private var captureSession: AVCaptureSession?
    private var recvLoopRunning = false
    private var frameCountWindow = 0
    private var fpsWindowStarted = Date()
    private var measuredFps: Double?
    private var snap = PhoneCamNdiUISnapshot()

    init(sourceName: String) {
        self.sourceName = sourceName
        super.init()
        snap.sdkLinked = PhoneCamNdi_isAvailable()
    }

    func startSending() {
        queue.async { [weak self] in
            guard let self else { return }
            self.stopRecvLocked()
            self.teardownCaptureLocked()
            self.destroySendLocked()
            guard PhoneCamNdi_isAvailable() else {
                self.snap.sending = false
                self.snap.sdkLinked = false
                self.snap.note = "NDI SDK 미링크 · 송출 불가 · \(PhoneCamNdiBridge.isolationNote)"
                self.publish()
                return
            }
            let created = sourceName.withCString { PhoneCamNdi_sendCreate($0) }
            guard let created else {
                self.snap.sending = false
                self.snap.note = "NDI send 생성 실패 · \(self.sourceName)"
                self.publish()
                return
            }
            self.sendRef = created
            let ok = self.startCaptureLocked()
            self.snap.sending = ok
            self.snap.receiving = false
            self.snap.sdkLinked = true
            self.snap.note = ok
                ? "NDI 송출 중 · \(self.sourceName) · \(PhoneCamNdiBridge.isolationNote)"
                : "카메라 세션 실패 · \(self.sourceName)"
            if !ok {
                self.destroySendLocked()
            }
            self.publish()
        }
    }

    func startReceiving(nameHint: String?) {
        queue.async { [weak self] in
            guard let self else { return }
            self.teardownCaptureLocked()
            self.destroySendLocked()
            self.stopRecvLocked()
            guard PhoneCamNdi_isAvailable() else {
                self.snap.receiving = false
                self.snap.sdkLinked = false
                self.snap.note = "NDI SDK 미링크 · 수신 불가 · \(PhoneCamNdiBridge.isolationNote)"
                self.publish()
                return
            }
            let hint = (nameHint?.isEmpty == false) ? nameHint! : self.sourceName
            let recv = "RoninControl-preview".withCString { PhoneCamNdi_recvCreate($0) }
            guard let recv else {
                self.snap.receiving = false
                self.snap.note = "NDI recv 생성 실패"
                self.publish()
                return
            }
            self.recvRef = recv
            let connected = hint.withCString { PhoneCamNdi_recvConnectByNameContains(recv, $0, 4000) }
            self.snap.receiving = connected
            self.snap.sending = false
            self.snap.sdkLinked = true
            self.snap.note = connected
                ? "NDI 수신 · \(hint) · \(PhoneCamNdiBridge.isolationNote)"
                : "NDI 소스 미발견 · \(hint)"
            self.publish()
            if connected {
                self.recvLoopRunning = true
                self.runRecvLoopLocked()
            } else {
                self.destroyRecvLocked()
            }
        }
    }

    func stopAll() {
        queue.async { [weak self] in
            guard let self else { return }
            self.teardownCaptureLocked()
            self.destroySendLocked()
            self.stopRecvLocked()
            self.snap.sending = false
            self.snap.receiving = false
            self.snap.preview = nil
            self.snap.resolution = nil
            self.snap.fps = nil
            self.snap.note = "NDI 중지 · 제어/BLE 소켓과 무관"
            self.publish()
        }
    }

    private func publish() {
        onUI?(snap)
    }

    private func startCaptureLocked() -> Bool {
        let session = AVCaptureSession()
        session.beginConfiguration()
        session.sessionPreset = .hd1280x720
        guard
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input)
        else {
            session.commitConfiguration()
            return false
        }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            return false
        }
        session.addOutput(output)
        if let conn = output.connection(with: .video), conn.isVideoOrientationSupported {
            conn.videoOrientation = .portrait
        }
        session.commitConfiguration()
        session.startRunning()
        captureSession = session
        frameCountWindow = 0
        fpsWindowStarted = Date()
        return true
    }

    private func teardownCaptureLocked() {
        captureSession?.stopRunning()
        captureSession = nil
    }

    private func destroySendLocked() {
        if let send = sendRef {
            PhoneCamNdi_sendDestroy(send)
        }
        sendRef = nil
    }

    private func destroyRecvLocked() {
        if let recv = recvRef {
            PhoneCamNdi_recvDestroy(recv)
        }
        recvRef = nil
    }

    private func stopRecvLocked() {
        recvLoopRunning = false
        destroyRecvLocked()
    }

    private func runRecvLoopLocked() {
        while recvLoopRunning {
            guard let recv = recvRef else { break }
            var data: UnsafeMutablePointer<UInt8>?
            var w: Int32 = 0
            var h: Int32 = 0
            var stride: Int32 = 0
            let ok = PhoneCamNdi_recvCaptureBGRA(recv, &data, &w, &h, &stride, 80)
            guard ok, let data else { continue }
            let image = Self.makeCGImage(bgra: data, width: Int(w), height: Int(h), stride: Int(stride))
            free(data)
            tickFpsLocked()
            snap.resolution = "\(w)×\(h)"
            snap.fps = measuredFps.map { String(format: "%.0f", $0) }
            if let image { snap.preview = image }
            publish()
        }
    }

    private func tickFpsLocked() {
        frameCountWindow += 1
        let elapsed = Date().timeIntervalSince(fpsWindowStarted)
        if elapsed >= 1.0 {
            measuredFps = Double(frameCountWindow) / elapsed
            frameCountWindow = 0
            fpsWindowStarted = Date()
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer), let send = sendRef else { return }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let w = CVPixelBufferGetWidth(pb)
        let h = CVPixelBufferGetHeight(pb)
        let stride = CVPixelBufferGetBytesPerRow(pb)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        PhoneCamNdi_sendBGRA(send, ptr, Int32(w), Int32(h), Int32(stride), 30, 1)
        tickFpsLocked()
        snap.resolution = "\(w)×\(h)"
        snap.fps = measuredFps.map { String(format: "%.0f", $0) }
        if frameCountWindow % 5 == 0 {
            snap.preview = Self.makeCGImage(bgra: UnsafeMutablePointer(mutating: ptr), width: w, height: h, stride: stride)
        }
        publish()
    }

    private static func makeCGImage(bgra: UnsafePointer<UInt8>, width: Int, height: Int, stride: Int) -> CGImage? {
        guard width > 0, height > 0, stride >= width * 4 else { return nil }
        let cs = CGColorSpaceCreateDeviceRGB()
        let data = UnsafeMutableRawPointer(mutating: UnsafeRawPointer(bgra))
        guard let ctx = CGContext(
            data: data,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: stride,
            space: cs,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return nil }
        return ctx.makeImage()
    }
}
