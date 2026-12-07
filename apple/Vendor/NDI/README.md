# NDI SDK (로컬 Vendor)

Vizrt NDI SDK는 **재배포 금지**입니다. `lib/`·`include/`는 git에 올리지 않습니다.

## 채우기

```bash
# 저장소 루트에서
bash apple/Vendor/NDI/fetch-ndi-sdk.sh
```

설치 결과:

- `include/Processing.NDI.Lib.h` 등
- `lib/iOS/libndi_ios.a`
- `lib/macOS/libndi.dylib` (참고용)
- `licenses/libndi_licenses.txt`

Xcode는 `RONIN_HAS_NDI_SDK=1` + `-lndi_ios`로 링크합니다. soft/hard °와 무관합니다.
