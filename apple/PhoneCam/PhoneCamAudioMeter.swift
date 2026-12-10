import AVFoundation
import Combine
import Foundation

/// 미리보기용 스테레오 레벨(0…1). NDI 송출 경로와 큐를 공유하지 않음.
@MainActor
final class PhoneCamAudioMeter: ObservableObject {
    @Published private(set) var left: CGFloat = 0
    @Published private(set) var right: CGFloat = 0

    private var engine: AVAudioEngine?
    private var decayTimer: Timer?

    /// - Parameter requestIfNeeded: true면 미결정 시 시스템 권한 시트.  
    ///   화면 진입 직후 요청하면 격자가 다이얼로그 뒤로 가려져 오판되므로,  
    ///   미리보기는 false · 송출 시작 때만 true.
    func start(requestIfNeeded: Bool = false) {
        stop()
        #if canImport(UIKit)
        switch AVAudioSession.sharedInstance().recordPermission {
        case .denied:
            return
        case .undetermined:
            guard requestIfNeeded else { return }
            AVAudioSession.sharedInstance().requestRecordPermission { [weak self] ok in
                Task { @MainActor in
                    if ok { self?.start(requestIfNeeded: false) }
                }
            }
            return
        default:
            break
        }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, options: [.mixWithOthers, .defaultToSpeaker])
            try session.setActive(true, options: [])
        } catch {
            return
        }
        #endif
        let eng = AVAudioEngine()
        let input = eng.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { return }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let channelData = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            guard frames > 0 else { return }
            let ch = Int(buffer.format.channelCount)
            let l = Self.rms(channelData[0], frames: frames)
            let r = ch > 1 ? Self.rms(channelData[1], frames: frames) : l
            Task { @MainActor in
                guard let self else { return }
                self.left = min(1, self.left * 0.85 + l * 0.15)
                self.right = min(1, self.right * 0.85 + r * 0.15)
            }
        }
        do {
            try eng.start()
            engine = eng
            decayTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.left = max(0, self.left * 0.88)
                    self.right = max(0, self.right * 0.88)
                }
            }
        } catch {
            input.removeTap(onBus: 0)
            engine = nil
        }
    }

    func stop() {
        decayTimer?.invalidate()
        decayTimer = nil
        if let eng = engine {
            eng.inputNode.removeTap(onBus: 0)
            eng.stop()
        }
        engine = nil
        left = 0
        right = 0
    }

    private static func rms(_ ptr: UnsafePointer<Float>, frames: Int) -> CGFloat {
        var sum: Float = 0
        for i in 0..<frames {
            let s = ptr[i]
            sum += s * s
        }
        let mean = sum / Float(max(frames, 1))
        // 대략적인 VU 스케일
        return CGFloat(min(1, sqrt(mean) * 8))
    }
}
