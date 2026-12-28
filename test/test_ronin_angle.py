#!/usr/bin/env python3
"""정지 뒤 로닌 각도가 0/0 으로 바뀌거나 저장되지 않는지 봅니다. 맥에서만 돌고 장비에는 연결하지 않습니다."""
from __future__ import annotations
import pathlib, re, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
APP = ROOT / "apple/RoninControl"


def body(source: str, start: str) -> str:
    """`start` 로 시작하는 함수의 중괄호 안쪽."""
    at = source.index("{", source.index(start))
    depth = 0
    for i in range(at, len(source)):
        depth += {"{": 1, "}": -1}.get(source[i], 0)
        if depth == 0:
            return source[at:i]
    raise AssertionError(start)


def screen_errors() -> list[str]:
    """화면 코드가 각도 기억을 실제로 거치는지. 고치기 전 코드에서는 실패합니다."""
    screen = (APP / "Views/StudioControlScreen.swift").read_text(encoding="utf-8")
    errors = []
    after_stop = [m for m in re.findall(r"func (\w*Ronin\w*AfterStop)\(", screen)]
    if not after_stop:
        errors.append("정지 뒤 처리 함수를 찾지 못했습니다.")
    for name in after_stop:
        code = body(screen, f"func {name}(")
        if re.search(r"\byaw = 0\b|setRoninPose\([^)]*yaw: 0", code):
            errors.append(f"{name}: 정지하면 각도를 0 으로 바꿉니다.")
        if "persistAimAfterMotion" in code:
            errors.append(f"{name}: 보드의 0° 는 그대로인데 기본 시선을 옮깁니다.")
    saves = re.findall(r"roninScenes\[idx\]\.saved = true", screen)
    guarded = "func saveRoninScene(" in screen and "aimKnown" in body(screen, "func saveRoninScene(")
    if not guarded:
        errors.append("각도를 모를 때 프리셋 저장을 막지 않습니다.")
    if len(saves) - ("roninScenes[idx].name = \"로닌 1\"" in screen) > 1:
        errors.append("프리셋을 저장하는 곳이 여러 군데입니다.")
    limit = body(screen, "func syncRoninLimitHomeEstimate(")
    if not re.search(r"\byaw = 0\b|yaw: 0", limit):
        errors.append("한계 자동 홈 뒤에는 0 으로 맞춰야 합니다.")
    return errors


def main() -> int:
    errors = screen_errors()
    for text in errors:
        print("FAIL", text)
    keeper = APP / "Model/RoninAngleKeeper.swift"
    if not keeper.exists():
        print("FAIL 각도 기억 파일이 없습니다.")
        return 1
    with tempfile.TemporaryDirectory() as tmp:
        exe = pathlib.Path(tmp) / "cases"
        subprocess.run(
            ["xcrun", "swiftc", "-parse-as-library", "-o", str(exe), str(keeper), str(ROOT / "test/ronin_angle_cases.swift")],
            check=True,
        )
        ran = subprocess.run([str(exe)])
    return 1 if errors or ran.returncode else 0


if __name__ == "__main__":
    sys.exit(main())
