# Smart Control - OZMO (Android)

표시 제목 **Smart Control - OZMO**, 아이콘 밑 이름 **Smart OZMO**(예전 이름 NDI Mobile Control). 카메라 폰을 TCP 9091로 조종하는 **컨트롤러**.

| 앱 | 폴더 | 역할 |
| --- | --- | --- |
| NDI Mobile Camera | `android/PhoneCam` | 송출·OM BLE·TCP 서버 |
| Smart Control - OZMO | `android/MobileControl` | 조작(이 폴더) · 칸별 NDI 미리보기 |

## 1.3 의도 (iOS TF17 + Osmo 가림 제거)

- 탭=카메라 이름(미선택 「카메라」) · NDI는 선택 시트만
- 16:9 미리보기 letterbox · Osmo 칩·페어는 패드 **위** 고정 · 프리셋만 스크롤
- 하단 패드 고정 높이 · 시스템 inset · Osmo 페어 하단 시트=경유 TCP만(Control 직접 BLE 스캔 없음 · Control→WiFi→폰→BLE→Osmo)
- 프리셋 2열 · 탭=실행 · 길게=이름 입력 후 저장
- Osmo 연결됨 즉시 표시 · 장소 저장/선택 · TCP 고급 숨김 · LOCALHOST 없음

## 빌드·배치

```bash
cd android/MobileControl
# local.properties sdk.dir · Vendor/NDI · jniLibs에 libndi.so
./gradlew assembleRelease
cp app/build/outputs/apk/release/app-release.apk \
  ../../EXE/안드로이드/NDIMobileControl-안드로이드-1.3.apk
```

APK는 `Dev/Ronin_Controller/EXE/안드로이드/`에 둡니다. 「된다」·부분 TF 금지.
