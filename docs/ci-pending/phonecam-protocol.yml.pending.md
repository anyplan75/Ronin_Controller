# phonecam-protocol.yml — 푸시 보류

이 저장소 푸시 토큰에 GitHub `workflow` 스코프가 없어
`.github/workflows/phonecam-protocol.yml` 을 원격에 올리지 못했습니다.

로컬에 두었던 내용(참고):

```yaml
name: phonecam-protocol
on:
  pull_request:
  push:
    paths:
      - "esp32-c3/include/dji_duml.h"
      - "test/**"
      - "apple/RoninControl/PhoneCam/**"
      - "android/PhoneCam/**"
      - ".github/workflows/phonecam-protocol.yml"
jobs:
  protocol:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: DUML · protocol tests
        run: python3 test/test_protocol.py
```

권한 있는 계정으로 위 파일을 `.github/workflows/phonecam-protocol.yml` 에 올리면 #35에 체크가 생깁니다.
현재 #35는 **기존 CI 체크 0건**(워크플로 없음)입니다.
