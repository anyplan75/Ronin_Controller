#!/usr/bin/env python3
"""beforeShellExecution: TestFlight / ASC / APK 배포·업로드 셸 명령 차단.

기본은 막는다. 에이전트가 허용 파일을 만들어도 통과하지 않는다.
배포 명령은 사용자가 그 명령을 직접 승인할 때만 통과한다.
준이 「배포해」라고 한 뒤의 한 번 업로드도, 각 배포 명령마다 그 승인이 필요하다.
다음 배포는 다시 「배포해」와 그 명령 승인이 필요하다.
"""
import json
import os
import re
import sys

# 차단 패턴: TF/ASC IPA 업로드 · 릴리즈 아카이브/익스포트 · APK 릴리즈 · Drive APK CLI
DENY_RE = re.compile(
    r"""(?ix)
    # App Store Connect / TestFlight
    \bxcrun\s+altool\b
    | \baltool\b[^\n]*--upload-app
    | \biTMSTransporter\b
    | \btransporter\b
    | \bnotarytool\s+submit\b
    | \bfastlane\s+(beta|release|upload|deliver|pilot|supply)\b
    # IPA 산출 (업로드 직전 단계)
    | \bxcodebuild\b[^\n]*\barchive\b
    | \bxcodebuild\b[^\n]*-exportArchive\b
    # Android 릴리즈 APK/AAB
    | \bassembleRelease\b
    | \bbundleRelease\b
    | \bgradlew\b[^\n]*\b(assembleRelease|bundleRelease)\b
    | \bbundletool\b
    # Drive / 클라우드 APK·IPA 업로드 CLI
    | \bgcloud\b[^\n]*\b(drive|storage)\b[^\n]*\b(upload|cp|copy)\b
    | \brclone\b[^\n]*\b(copy|move|sync)\b[^\n]*\.(apk|ipa|aab)\b
    | \bcurl\b[^\n]*\b(googleapis\.com/upload|drive\.google\.com)[^\n]*
    | \bcurl\b[^\n]*\.(apk|ipa|aab)\b[^\n]*\b(-T|--upload-file|UPLOAD)
    """
)

ALLOW_ENV = "CURSOR_ALLOW_DEPLOY"
MSG = "사용자 배포 승인 필요"


def main() -> None:
    try:
        data = json.load(sys.stdin)
    except Exception:
        data = {}
    cmd = data.get("command") or data.get("command_line") or ""
    # 운영자가 훅 프로세스 환경에 직접 넣은 경우만. 명령 앞 환경변수·허용 파일은 보지 않는다.
    if os.environ.get(ALLOW_ENV) in ("1", "true", "YES", "yes"):
        print(json.dumps({"permission": "allow"}))
        return
    if DENY_RE.search(cmd):
        print(
            json.dumps(
                {
                    "permission": "ask",
                    "user_message": (
                        f"{MSG} — 「배포해」라고 한 이번 업로드만 허용합니다. "
                        "이 배포 명령을 승인하세요."
                    ),
                    "agent_message": (
                        f"{MSG} — 기본은 차단입니다. 허용 파일을 만들어도 통과하지 않습니다. "
                        "사용자가 이 배포 명령을 승인해야만 진행합니다."
                    ),
                },
                ensure_ascii=False,
            )
        )
        return
    print(json.dumps({"permission": "allow"}))


if __name__ == "__main__":
    main()
