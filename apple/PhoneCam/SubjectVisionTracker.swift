import Foundation
import CoreVideo
import CoreGraphics
#if canImport(Vision)
import Vision
#endif

/// Vision 기반 인물·객체 추적(≤480p · 15~20fps 샘플링은 호출측에서).
/// Tap-to-Track: 탭 정규화 좌표로 객체 잠금. 자동: 가장 크거나 중앙에 가까운 인물.
final class SubjectVisionTracker {
    struct Detection {
        var rect: CGRect
        var confidence: Float
        var isHuman: Bool
    }

    private(set) var lockedRect: CGRect?
    private var tapPoint: CGPoint?
    #if canImport(Vision)
    private var objectRequest: VNTrackObjectRequest?
    private var sequenceHandler = VNSequenceRequestHandler()
    private var lastObservation: VNDetectedObjectObservation?
    #endif

    func clearLock() {
        lockedRect = nil
        tapPoint = nil
        #if canImport(Vision)
        objectRequest = nil
        lastObservation = nil
        #endif
    }

    /// 프리뷰 탭(정규화 0…1). 다음 프레임에서 근처 인물/객체 잠금.
    func tapToTrack(at normalized: CGPoint) {
        tapPoint = CGPoint(
            x: min(1, max(0, normalized.x)),
            y: min(1, max(0, normalized.y))
        )
        lockedRect = nil
        #if canImport(Vision)
        objectRequest = nil
        lastObservation = nil
        #endif
    }

    /// pixelBuffer는 BGRA/또는 Vision이 받는 포맷. 결과는 정규화(원점=좌상단, Vision은 좌하단 → 변환).
    func process(pixelBuffer: CVPixelBuffer) -> Detection? {
        #if canImport(Vision)
        // 1) 기존 객체 추적 유지
        if let req = objectRequest {
            do {
                try sequenceHandler.perform([req], on: pixelBuffer)
                if let obs = req.results?.first as? VNDetectedObjectObservation, obs.confidence >= 0.25 {
                    lastObservation = obs
                    let rect = visionToUI(obs.boundingBox)
                    lockedRect = rect
                    return Detection(rect: rect, confidence: obs.confidence, isHuman: true)
                } else {
                    objectRequest = nil
                    lastObservation = nil
                }
            } catch {
                objectRequest = nil
            }
        }

        // 2) 인물 사각형 감지
        let human = VNDetectHumanRectanglesRequest()
        if #available(iOS 15.0, *) {
            human.upperBodyOnly = false
        }
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        do {
            try handler.perform([human])
        } catch {
            return nil
        }
        let boxes: [Detection] = (human.results ?? []).map { obs in
            Detection(rect: visionToUI(obs.boundingBox), confidence: obs.confidence, isHuman: true)
        }

        // 탭 잠금: 탭 지점 포함 또는 가장 가까운 박스 → VNTrackObjectRequest
        if let tap = tapPoint {
            tapPoint = nil
            if let best = boxes.min(by: { dist($0.rect, tap) < dist($1.rect, tap) }),
               dist(best.rect, tap) < 0.35 {
                startObjectTrack(pixelBuffer: pixelBuffer, rectUI: best.rect)
                lockedRect = best.rect
                return Detection(rect: best.rect, confidence: best.confidence, isHuman: true)
            }
            // 인물 없으면 탭 주변 작은 박스로 추적 시도
            let seed = CGRect(x: tap.x - 0.08, y: tap.y - 0.12, width: 0.16, height: 0.24)
                .standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            if seed.width > 0.02, seed.height > 0.02 {
                startObjectTrack(pixelBuffer: pixelBuffer, rectUI: seed)
                lockedRect = seed
                return Detection(rect: seed, confidence: 0.4, isHuman: false)
            }
        }

        if lockedRect != nil, let match = bestMatch(to: lockedRect!, in: boxes) {
            lockedRect = match.rect
            return match
        }

        // 자동: 가장 크거나 중앙에 가까운 인물
        guard let pick = pickAuto(boxes) else { return nil }
        return pick
        #else
        return nil
        #endif
    }

    #if canImport(Vision)
    private func startObjectTrack(pixelBuffer: CVPixelBuffer, rectUI: CGRect) {
        let vRect = uiToVision(rectUI)
        let obs = VNDetectedObjectObservation(boundingBox: vRect)
        let req = VNTrackObjectRequest(detectedObjectObservation: obs)
        req.trackingLevel = .accurate
        objectRequest = req
        lastObservation = obs
        try? sequenceHandler.perform([req], on: pixelBuffer)
        if let updated = req.results?.first as? VNDetectedObjectObservation {
            lastObservation = updated
            lockedRect = visionToUI(updated.boundingBox)
        }
    }
    #endif

    private func pickAuto(_ boxes: [Detection]) -> Detection? {
        guard !boxes.isEmpty else { return nil }
        // 점수 = 면적 − 중앙 거리 가중
        return boxes.max { a, b in
            score(a) < score(b)
        }
    }

    private func score(_ d: Detection) -> Float {
        let area = Float(d.rect.width * d.rect.height)
        let cx = Float(d.rect.midX)
        let cy = Float(d.rect.midY)
        let distC = sqrt((cx - 0.5) * (cx - 0.5) + (cy - 0.5) * (cy - 0.5))
        return area * 2.5 - distC
    }

    private func bestMatch(to ref: CGRect, in boxes: [Detection]) -> Detection? {
        boxes.max { a, b in iou(a.rect, ref) < iou(b.rect, ref) }
            .flatMap { iou($0.rect, ref) > 0.05 ? $0 : nil }
    }

    private func dist(_ r: CGRect, _ p: CGPoint) -> CGFloat {
        let dx = r.midX - p.x
        let dy = r.midY - p.y
        return sqrt(dx * dx + dy * dy)
    }

    private func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        if inter.isNull { return 0 }
        let u = a.width * a.height + b.width * b.height - inter.width * inter.height
        if u <= 0 { return 0 }
        return (inter.width * inter.height) / u
    }

    /// Vision(좌하단 원점) → UI(좌상단 원점).
    private func visionToUI(_ r: CGRect) -> CGRect {
        CGRect(x: r.origin.x, y: 1 - r.origin.y - r.height, width: r.width, height: r.height)
    }

    private func uiToVision(_ r: CGRect) -> CGRect {
        CGRect(x: r.origin.x, y: 1 - r.origin.y - r.height, width: r.width, height: r.height)
    }
}
