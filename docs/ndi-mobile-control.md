# Smart Control - OZMO(예전 이름 NDI Mobile Control) — 짧은 스펙 (준 확정 2026-12-08, 이름 2026-12-28)

전부 통과·실기 눈확인 전 「된다」·부분 TF 금지. 무대/#40 TF123과 파일 충돌 피함 → worktree `ronin-ndi-mobile-control` · 브랜치 `cursor/ndi-mobile-control-c472`.

## 앱 역할

| 앱 | 표시 제목 | 역할 |
| --- | --- | --- |
| **RoninControl** | RoninControl | PTZ·로닌·고정·조명만. **Osmo 탭/폰캠 연동 제거** |
| **NDI Mobile Camera** | NDI Mobile Camera | 카메라 폰 호스트(NDI 송출 + OM BLE + TCP 9091 서버) |
| **NDI Mobile Control**(코드 이름) | Smart Control - OZMO | 컨트롤러(NDI 간단 미리보기 + TCP 9091 클라이언트 + 패드). **별도 앱** |

## 플랫폼

- Mac / iPad / iPhone / Android
- 번들·패키지(자리): Apple `com.anyplan75.NDIMobileControl` · Android `com.anyplan75.ndimobilecontrol`
- APK: `Dev/Ronin_Controller/EXE/안드로이드/` · iOS TF: 맥미니(전부 통과 후만)

## UI

### Mac · iPad
- 전체화면 **세로 3등분**, 최대 **3대 동시**
- 각 칸 위→아래: **NDI 간단 미리보기(구도만)** → **저장 프리셋** → **맨 아래 PTZ용 패드**

### iPhone
- 같은 칸 구성이지만 **한 칸만** 표시
- **탭으로 3대 중 선택**

### Android
- Control `android/MobileControl` APK **1.3**: 탭=카메라명 · NDI 시트 · 16:9 · Osmo 칩·페어는 패드 위 고정 · 프리셋 스크롤 · 하단 페어 시트·inset · 남는사각 원·모서리 줌/요 · 장소 · TCP 고급 숨김 · LOCALHOST 없음.
- Camera `android/PhoneCam` APK **1.5**(TF8 UI): LIVE · 가로송출 기본/세로송출 버튼 · 미리보기 · 이름·IP · 더보기. 송출 1280×720↔720×1280.
- 보관: `EXE/안드로이드/NDIMobileCamera-안드로이드-1.7.apk` · `NDIMobileControl-안드로이드-1.5.apk`

## 제어·영상 규칙

- 제어: TCP 9091 · `_ronin-phonecam._tcp` · Latest-Wins · deadman(손 떼면 정지)
- NDI: 영상만. 제어 JSON·BLE와 소켓·스레드 공유 금지
- Camera NDI 이름: 기본·커스텀 모두 **`RoninPhoneCam-` 접두 유지**(Control 폰캠 판별용)
- Control NDI 판별: 폰캠 표식→Osmo · **확실 PTZ**(Visca/ONVIF/단어경계 ptz)만 Visca · **그 외→미리보기**(「폰캠 아니면 PTZ」 금지)
- soft/hard °·NDI SDK 수신 픽셀: **추측 확정 금지**. SDK/실측 전은 UI 자리
- 스마트인터컴: 설정에서 이름·전화번호·비밀번호로 로그인. 초대 비밀번호는 쓰지 않음. 지시 표시는 컨트롤만 / 카메라에도.

## 배포 게이트

- 의도 항목 전부 통과 전 TF·「된다」 금지
- TF123 / PR #40 경로와 동시 편집 금지(이 worktree만)
