# NDI Mobile Camera — Android (RC-119)

표시명 **NDI Mobile Camera**. 패키지 `com.anyplan75.phonecam`.
카메라 폰 호스트 실기능(TCP·BLE·WakeLock·카메라). APK는 **Dev/<앱이름>/** 규칙.

## 구현
| 항목 | 상태 |
| --- | --- |
| TCP 9091 + mDNS `_ronin-phonecam._tcp` | 실구현 (`ControlHost`) |
| OM BLE FFF0 / FFF5 WwR / FFF4 · 40ms · 핸드셰이크 | 실구현 (`BleGimbal`) |
| WakeLock · 블랙아웃 | 실구현 (`WakeLockHelper`) |
| 카메라 미리보기 (Camera2) | 실구현 (`NdiBridge`) |
| NDI 송출 | `libndi`+JNI · UI=iOS Camera 헤더→미리보기·아이콘타일(LIVE·세로송출·IP·더보기) · 기본 가로 1280×720 · 세로 송출 토글(송출만) · 커스텀에도 `RoninPhoneCam-` 접두 유지. APK **1.7**(vc8). 실기 눈확인 전 「된다」 금지 |

## NDI SDK (Desktop tar)

1. `~/Desktop/NDI SDK/Install_NDI_SDK_v6_Android.tar.gz` → `Install_NDI_SDK_v6_Android.sh`
2. sh 안의 gzip 페이로드를 풀어 `NDI SDK for Android/` (`include`·`lib/*/libndi.so`)
3. `android/Vendor/NDI/` 로 복사(gitignore). `jniLibs` arm64/armeabi만.

## 빌드·배치

```bash
cd android/PhoneCam
# local.properties 에 sdk.dir=… (git 무시) · ndkVersion 26.1.10909125
./gradlew assembleRelease
cp app/build/outputs/apk/release/app-release.apk \
  ../../EXE/안드로이드/NDIMobileCamera-안드로이드-1.7.apk
# Drive: Dev/Ronin_Controller/EXE/안드로이드/ (공용 안드로이드 금지)
```

## APK 보관
`Dev/Ronin_Controller/EXE/안드로이드/NDIMobileCamera-안드로이드-1.7.apk` (git 미포함 · Drive 미러 동일)

컨트롤러는 iOS **RoninControl**(기존 TF). 이 앱은 ASC/TF **별도 등록**. soft/hard ° 추측 금지.
