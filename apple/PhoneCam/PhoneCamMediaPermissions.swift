import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(Photos)
import Photos
#endif
#if canImport(UIKit)
import UIKit
#endif

/// Camera/Control 공통: 첫 실행·연결 초반에 카메라·앨범 권한을 미리 받아
/// 나중에 LIVE·REC·스틸에서 막히지 않게 한다.
enum PhoneCamMediaPermissions {
    static func requestEarlyIfNeeded() {
        #if canImport(AVFoundation) && canImport(UIKit) && !os(macOS)
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { _ in }
        }
        #endif
        #if canImport(Photos) && canImport(UIKit) && !os(macOS)
        let photo = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if photo == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in }
        } else if photo == .authorized || photo == .limited {
            // 이미 허용
        } else {
            // 거부·제한 — 설정에서만 변경 가능. 여기서 재요청 안 함.
        }
        // Add-only 경로도 한 번 확인(구형 iOS 대비).
        let add = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if add == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { _ in }
        }
        #endif
    }
}
