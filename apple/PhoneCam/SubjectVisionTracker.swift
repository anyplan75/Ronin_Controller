import Foundation
import CoreVideo
import CoreGraphics
#if canImport(Vision)
import Vision
#endif

/// Vision 기반 인물·객체 추적(≤480p · 15~20fps 샘플링은 호출측에서).
/// Tap-to-Track: 탭 정규화 좌표로 객체 잠금. 자동: 가장 크거나 중앙에 가까운 인물.
/// 구역(머리/상반신/몸전체)은 감지 박스를 `SubjectTrackRegionBox`로 바꾼 뒤 조준·표시.
final class SubjectVisionTracker {
    struct Detection {
        var rect: CGRect
        var confidence: Float
        var isHuman: Bool
        /// 얼굴 박스면 true. 인물(상반신) 박스면 false.
        var isFace: Bool = true
    }

    var region: SubjectTrackRegion = .upperBody
    /// 세운 추적 영상 가로/세로. 시드 박스 픽셀 비율용.
    var frameAspect: CGFloat = 16.0 / 9.0
    /// 기종별 박스 배율(OM4 키움 · OM5 상반신 좁힘).
    var modelKind: OsmoMobileKind = .unknown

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

    /// 프리뷰 탭(정규화 0…1). 즉시 시드 잠금 + 다음 프레임에서 근처 인물/객체 갱신.
    func tapToTrack(at normalized: CGPoint) {
        let p = CGPoint(
            x: min(1, max(0, normalized.x)),
            y: min(1, max(0, normalized.y))
        )
        tapPoint = p
        // 즉시 시드 — 다음 프레임 전에도 stick/박스가 동작(준: 탭 후 무반응).
        lockedRect = SubjectTrackRegionBox.seed(around: p, region: region, frameAspect: frameAspect, kind: modelKind)
        #if canImport(Vision)
        objectRequest = nil
        lastObservation = nil
        #endif
    }

    /// pixelBuffer는 BGRA/또는 Vision이 받는 포맷. 결과는 정규화(원점=좌상단, Vision은 좌하단 → 변환).
    func process(pixelBuffer: CVPixelBuffer) -> Detection? {
        #if canImport(Vision)
        // 1) 기존 객체 추적 유지(이미 구역 박스로 시드됨)
        if let req = objectRequest {
            do {
                try sequenceHandler.perform([req], on: pixelBuffer)
                if let obs = req.results?.first as? VNDetectedObjectObservation, obs.confidence >= 0.08 {
                    let rect = visionToUI(obs.boundingBox)
                    // 흔들림 뒤 추적기가 다른 물체로 뛰면 버리고, 잠금 근처만 다시 찾는다.
                    if let prev = lockedRect, !SubjectTrackLock.acceptsTracker(candidate: rect, locked: prev) {
                        objectRequest = nil
                        lastObservation = nil
                    } else {
                        lastObservation = obs
                        lockedRect = rect
                        return Detection(rect: rect, confidence: obs.confidence, isHuman: true)
                    }
                } else {
                    objectRequest = nil
                    lastObservation = nil
                }
            } catch {
                objectRequest = nil
            }
        }

        // 2) 얼굴(+가능하면 인물) 감지 → 구역 박스로 변환
        // 머리를 고르면 얼굴만 쓰고, 얼굴이 없을 때만 인물 박스 위쪽을 머리로 자른다.
        let boxes = anchorsForRegion(detectAnchors(pixelBuffer: pixelBuffer))

        // 탭 잠금: 탭 지점 포함 또는 가장 가까운 박스 → VNTrackObjectRequest(구역 박스)
        if let tap = tapPoint {
            tapPoint = nil
            if let best = boxes.min(by: { dist($0.rect, tap) < dist($1.rect, tap) }),
               dist(best.rect, tap) < 0.35 {
                let regionRect = SubjectTrackRegionBox.fromDetection(
                    best.rect, region: region, frameAspect: frameAspect, kind: modelKind
                )
                startObjectTrack(pixelBuffer: pixelBuffer, rectUI: regionRect)
                lockedRect = regionRect
                return Detection(rect: regionRect, confidence: best.confidence, isHuman: true)
            }
            // 인물 없으면 탭 주변 구역 시드
            let seed = SubjectTrackRegionBox.seed(
                around: tap, region: region, frameAspect: frameAspect, kind: modelKind
            )
            if seed.width > 0.02, seed.height > 0.02 {
                startObjectTrack(pixelBuffer: pixelBuffer, rectUI: seed)
                lockedRect = seed
                return Detection(rect: seed, confidence: 0.4, isHuman: false)
            }
        }

        if let lock = lockedRect {
            // 잠금 뒤에는 가까운 대상만. 매칭 실패 시 다른 인물 pickAuto 금지.
            if let match = bestLockedMatch(to: lock, in: boxes) {
                let regionRect = SubjectTrackRegionBox.fromDetection(
                    match.rect, region: region, frameAspect: frameAspect, kind: modelKind
                )
                if SubjectTrackLock.centerDistance(regionRect, lock) <= SubjectTrackLock.maxCenterJump
                    || SubjectTrackLock.nearLock(match.rect, locked: lock) {
                    startObjectTrack(pixelBuffer: pixelBuffer, rectUI: regionRect)
                    lockedRect = regionRect
                    return Detection(rect: regionRect, confidence: match.confidence, isHuman: true)
                }
            }
            return Detection(rect: lock, confidence: 0.30, isHuman: true)
        }

        // 자동: 가장 크거나 중앙에 가까운 인물 → 구역(잠금 전에만)
        guard let pick = pickAuto(boxes) else { return nil }
        let regionRect = SubjectTrackRegionBox.fromDetection(
            pick.rect, region: region, frameAspect: frameAspect, kind: modelKind
        )
        return Detection(rect: regionRect, confidence: pick.confidence, isHuman: true)
        #else
        return nil
        #endif
    }

    #if canImport(Vision)
    /// 얼굴 우선, 없으면 인물 사각형(상반신/몸전체 요청에 맞춤).
    private func detectAnchors(pixelBuffer: CVPixelBuffer) -> [Detection] {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        var out: [Detection] = []

        let face = VNDetectFaceRectanglesRequest()
        try? handler.perform([face])
        for obs in face.results ?? [] {
            out.append(Detection(rect: visionToUI(obs.boundingBox), confidence: obs.confidence, isHuman: true, isFace: true))
        }
        // 얼굴이 있어도 상반신/몸 폴백을 같이 모아 원거리·옆모습 인식↑(오탐은 IOU·스코어로 걸름).
        let human = VNDetectHumanRectanglesRequest()
        if #available(iOS 15.0, *) {
            human.upperBodyOnly = (region != .fullBody)
        }
        try? handler.perform([human])
        for obs in human.results ?? [] {
            out.append(Detection(rect: visionToUI(obs.boundingBox), confidence: obs.confidence, isHuman: true, isFace: false))
        }
        return out
    }

    /// 머리 구역: 얼굴이 있으면 얼굴만. 없으면 인물 박스 위쪽을 머리 후보로.
    private func anchorsForRegion(_ boxes: [Detection]) -> [Detection] {
        guard region == .head else { return boxes }
        let faces = boxes.filter(\.isFace)
        if !faces.isEmpty { return faces }
        return boxes.map { det in
            var head = det
            head.rect = SubjectTrackRegionBox.headCrop(det.rect)
            return head
        }
    }

    private func startObjectTrack(pixelBuffer: CVPixelBuffer, rectUI: CGRect) {
        let vRect = uiToVision(rectUI)
        let obs = VNDetectedObjectObservation(boundingBox: vRect)
        let req = VNTrackObjectRequest(detectedObjectObservation: obs)
        // .fast: 폰에서 유실↓·따라감↑(.accurate는 부하로 인식 끊김·준 TF89).
        req.trackingLevel = .fast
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
            .flatMap { iou($0.rect, ref) > 0.03 ? $0 : nil }
    }

    /// 잠금 중심 근처만 고르고, 구역 박스가 잠금과 가장 많이 겹치는 것을 쓴다.
    private func bestLockedMatch(to lock: CGRect, in boxes: [Detection]) -> Detection? {
        let near = boxes.filter { SubjectTrackLock.nearLock($0.rect, locked: lock) }
        guard !near.isEmpty else { return nil }
        return near.max { a, b in
            let ar = SubjectTrackRegionBox.fromDetection(
                a.rect, region: region, frameAspect: frameAspect, kind: modelKind
            )
            let br = SubjectTrackRegionBox.fromDetection(
                b.rect, region: region, frameAspect: frameAspect, kind: modelKind
            )
            return iou(ar, lock) < iou(br, lock)
        }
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
