# Android 폰카메라 스텁 (RC-119)

카메라 폰 역할의 **Android 스텁**입니다. 아직 빌드·스토어 배포용이 아니고, iOS `PhoneCam/`·문서와 같은 프로토콜 자리를 Kotlin으로 잡아 둔 것입니다.

## 역할
- NDI 송출 자리(실 SDK 미연동)
- TCP 9091 제어 서버 · mDNS `_ronin-phonecam._tcp`
- OM4/OM5/OM6/Osmo BLE Central → FFF0 / FFF5 WwR / FFF4
- DUML 0x55 · CmdSet 0x04 stick · deadman 0×3 · recenter · mode
- soft/hard ° 한계: **빈 자리**(실측 전, 숫자 넣지 않음)

## 폴더
```
android/PhoneCam/
  README.md
  app/src/main/java/com/anyplan75/phonecam/
    DumlFrame.kt
    GimbalProtocolAdapter.kt
    ControlHostStub.kt
    BleGimbalStub.kt
    NdiBridgeStub.kt · WakeLockStub.kt
  app/src/main/AndroidManifest.xml
```

컨트롤러는 기존 Ronin iOS/Mac 앱 「폰캠」시트입니다. 이 모듈은 **카메라 폰**만 담당합니다.

## 다음에
1. Gradle 프로젝트로 묶어 실기기 빌드
2. NDI SDK · BLE 실연결
3. OM soft/hard 실측 후 Adapter만 채움
