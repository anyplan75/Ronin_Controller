# NDI Mobile Control (Android)

표시 제목 **NDI Mobile Control**. 카메라 폰을 TCP 9091로 조종하는 **컨트롤러**.

| 앱 | 폴더 | 역할 |
| --- | --- | --- |
| NDI Mobile Camera | `android/PhoneCam` | 송출·OM BLE·TCP 서버 |
| NDI Mobile Control | `android/MobileControl` | 조작(이 폴더) · 칸별 NDI 미리보기 |

## 1.1 의도 (iOS #45 맞춤)

- 칸마다 카메라 직접 선택(전역 리스트만으로 다른 칸에 넣지 않음)
- 미리보기: 크게 · 저대역(`bandwidth_lowest`) · fit · 위정렬 · 아래 잘림 금지
- LOCALHOST·127.0.0.1 문구 제거
- 슬롯별 저장 NDI 이름/IP 유지

## 빌드·배치

```bash
cd android/MobileControl
# local.properties sdk.dir · Vendor/NDI · jniLibs에 libndi.so
./gradlew assembleRelease
cp app/build/outputs/apk/release/app-release.apk \
  ../../EXE/안드로이드/NDIMobileControl-안드로이드-1.1.apk
```

APK는 `Dev/Ronin_Controller/EXE/안드로이드/`에 둡니다. 「된다」·부분 TF 금지.
