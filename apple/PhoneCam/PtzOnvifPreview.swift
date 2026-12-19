import Combine
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO

/// PTZ ONVIF 스냅샷 미리보기. iOS AVPlayer는 RTSP가 약해서 JPEG 폴링으로 보고 Vision에 넘긴다.
/// RTSP URL은 해석만 보관(안드 ExoPlayer·기록용). NDI 추적은 건드리지 않음 — RTSP 칸이면 여기 프레임만 추적.
@MainActor
final class PtzOnvifPreview: ObservableObject {
    @Published private(set) var previewImage: CGImage?
    @Published private(set) var statusNote: String = ""
    @Published private(set) var activeHost: String = ""
    @Published private(set) var rtspURL: URL?
    @Published private(set) var isRunning = false

    /// Vision 추적용. Session이 붙임.
    var onFrame: ((CVPixelBuffer, Bool) -> Void)?

    private var snapshotURL: URL?
    private var user = ""
    private var password = ""
    private var pollTask: Task<Void, Never>?

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        isRunning = false
        previewImage = nil
        snapshotURL = nil
        rtspURL = nil
        activeHost = ""
        statusNote = ""
    }

    /// 호스트를 고르면 ONVIF로 스트림·스냅샷을 찾고 JPEG 폴링을 시작한다.
    func start(host: String, endpoint: String = "", user: String = "", password: String = "") {
        let clean = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        stop()
        activeHost = clean
        self.user = user
        self.password = password
        if user.isEmpty && password.isEmpty {
            let saved = OnvifStream.loadCredentials(host: clean)
            self.user = saved.user
            self.password = saved.password
        } else {
            OnvifStream.saveCredentials(host: clean, user: user, password: password)
        }
        isRunning = true
        statusNote = "ONVIF 연결 중 · \(clean)"
        pollTask = Task { [weak self] in
            await self?.resolveAndPoll(endpoint: endpoint)
        }
    }

    private func resolveAndPoll(endpoint: String) async {
        let host = activeHost
        let media = await OnvifStream.resolveMedia(
            host: host,
            endpoint: endpoint,
            user: user,
            password: password
        )
        guard !Task.isCancelled else { return }
        rtspURL = media?.rtsp
        snapshotURL = media?.snapshot
        if snapshotURL == nil, let rtsp = media?.rtsp {
            statusNote = "스냅샷 없음 · RTSP \(rtsp.host ?? host) (iOS는 ONVIF JPEG 필요)"
        } else if snapshotURL != nil {
            statusNote = "ONVIF 미리보기 · \(host)"
        } else {
            statusNote = "ONVIF 미디어를 못 찾음 · 로그인(고급) 확인"
        }
        // 스냅샷이 없어도 짧은 폴링 루프는 유지해 재시도.
        while !Task.isCancelled, isRunning, activeHost == host {
            await pullOneFrame()
            try? await Task.sleep(nanoseconds: 180_000_000) // ~5.5fps
        }
    }

    private func pullOneFrame() async {
        guard let snap = snapshotURL else { return }
        guard let data = await OnvifStream.fetchSnapshotJPEG(url: snap, user: user, password: password) else {
            if statusNote.localizedCaseInsensitiveContains("미리보기") {
                statusNote = "스냅샷 실패 · 로그인(고급) 또는 ONVIF 확인"
            }
            return
        }
        guard let cg = makeCGImage(data: data) else { return }
        previewImage = cg
        if let pb = makePixelBuffer(cg: cg) {
            let portrait = cg.height > cg.width
            onFrame?(pb, portrait)
        }
        if !statusNote.contains("미리보기") {
            statusNote = "ONVIF 미리보기 · \(activeHost)"
        }
    }

    private func makeCGImage(data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
    }

    private func makePixelBuffer(cg: CGImage) -> CVPixelBuffer? {
        let w = cg.width
        let h = cg.height
        var buffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, w, h,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytes = CVPixelBufferGetBytesPerRow(buffer)
        guard let ctx = CGContext(
            data: base, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: bytes,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buffer
    }
}
