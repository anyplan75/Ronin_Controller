#!/usr/bin/env python3
"""beforeShellExecution: TestFlight / ASC / APK 배포·업로드 셸 명령 차단.

이 프로젝트 실제 사용 근거(작업일지·android README):
  xcrun altool / altool --upload-app, xcodebuild archive·exportArchive,
  ./gradlew assembleRelease, Drive APK 업로드(셸·CLI 경로).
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
    if os.environ.get(ALLOW_ENV) in ("1", "true", "YES", "yes"):
        print(json.dumps({"permission": "allow"}))
        return
    if DENY_RE.search(cmd):
        print(
            json.dumps(
                {
                    "permission": "deny",
                    "user_message": MSG,
                    "agent_message": (
                        f"{MSG} — 「배포해」라고 명시한 뒤에만 "
                        "TestFlight/ASC/APK 업로드·릴리즈 빌드를 실행하세요. "
                        f"(임시 허용: {ALLOW_ENV}=1)"
                    ),
                },
                ensure_ascii=False,
            )
        )
        return
    print(json.dumps({"permission": "allow"}))


if __name__ == "__main__":
    main()
