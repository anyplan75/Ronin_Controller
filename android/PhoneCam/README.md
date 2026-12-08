# NDI Mobile Camera — Android (RC-119)

표시명 **NDI Mobile Camera**. 패키지 `com.anyplan75.phonecam`.
카메라 폰 역할 스텁. 맥미니에서 Gradle 빌드 후 APK를 `EXE/안드로이드/` 로 복사.

```bash
cd android/PhoneCam
# local.properties 에 sdk.dir=… (git 무시)
./gradlew assembleRelease
cp app/build/outputs/apk/release/app-release.apk \
  ../../EXE/안드로이드/NDIMobileCamera-안드로이드-1.0.apk
```

## 역할
- NDI 송출 자리(SDK 미연동)
- TCP 9091 · mDNS `_ronin-phonecam._tcp`
- OM BLE · DUML · Write 40ms 스로틀 · 핸드셰이크(status→wake→keepalive)
- 연결실패 3회 → GATT refresh + 재스캔
- soft/hard °: 빈 자리

## APK 보관
`EXE/안드로이드/NDIMobileCamera-안드로이드-<버전>.apk` (git 미포함)

컨트롤러는 iOS **RoninControl**(기존 TF). 이 앱은 ASC/TF **별도 등록**.
