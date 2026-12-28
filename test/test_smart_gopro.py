#!/usr/bin/env python3
"""Smart Control - GOPRO 의 아이폰 앱과 안드로이드 앱이 같은 표와 글을 쓰는지 검사합니다.

    python3 test/test_smart_gopro.py

파일의 글만 읽습니다. 보드나 카메라에는 연결하지 않습니다.
"""

from __future__ import annotations

import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parents[1]
SWIFT = ROOT / "apple/SmartControlGoPro"
SHARED = ROOT / "apple/RoninControl"
ANDROID = ROOT / "android/SmartControlGoPro/app/src/main"
KOTLIN = ANDROID / "java/com/anyplan75/smartcontrolgopro"

# 아이폰: 화면 읽기 기능이 읽는 이름, 응답이 끊겼을 때의 기록(안드로이드는 통신 라이브러리가 대신 끊습니다).
ONLY_SWIFT = {"연결 방식", "보내는 중", "보드가 답하지 않아 다시 붙습니다."}
# 안드로이드: 선택 창의 취소 단추, 화면 읽기 기능이 읽는 글, 저장 파일 이름.
ONLY_KOTLIN = {"취소", "{}, 보내는 중", "[스마트고프로]_설정"}
# 위의 표 검사에서 따로 보는 파일입니다.
TABLES = {"GoProCatalog.kt", "BoardLink.kt"}


def read(path: pathlib.Path) -> str:
    return path.read_text(encoding="utf-8")


def swift_settings() -> list:
    result = []
    for block in read(SHARED / "Protocol/GoProCatalog.swift").split("GoProSettingSpec(")[1:]:
        head = re.search(r'id: (\d+),\s*title: "([^"]+)"', block)
        options = re.findall(r'GoProOption\(value: (\d+), label: "([^"]+)"\)', block)
        result.append((int(head[1]), head[2], [(int(v), t) for v, t in options]))
    return result


def kotlin_settings() -> list:
    body = read(KOTLIN / "GoProCatalog.kt").split("val settings")[1].split("val actionModes")[0]
    result = []
    for block in body.split("GoProSettingSpec(")[1:]:
        head = re.search(r'(\d+), "([^"]+)"', block)
        options = re.findall(r'GoProOption\((\d+), "([^"]+)"\)', block)
        result.append((int(head[1]), head[2], [(int(v), t) for v, t in options]))
    return result


def action_modes(text: str) -> list:
    body = text.split("val actionModes" if "val actionModes" in text else "static let actionModes")[1]
    body = re.split(r"\n    [\])]", body)[0]
    return [(int(v, 16), t) for v, t in re.findall(r'\((0x[0-9A-Fa-f]+), "([^"]+)"\)', body)]


def literals(text: str, mark: str, close: str) -> list:
    """글 사이에 끼운 값(스위프트 \\(…), 코틀린 ${…})을 {} 로 바꾸고, 그 안에 든 글도 따로 모읍니다."""
    inside = []
    while (start := text.find(mark)) >= 0:
        depth, end = 1, start + len(mark)
        while depth and end < len(text):
            depth += (text[end] == mark[-1]) - (text[end] == close)
            end += 1
        inside += literals(text[start + len(mark):end - 1], mark, close)
        text = text[:start] + "\0" + text[end:]
    return re.findall(r'"([^"]*)"', text.replace("\0", "{}")) + inside


def screen_text(paths: list) -> set:
    """한글이 든 글을 모읍니다. 값이 끼어드는 자리는 두 언어 모두 {} 로 맞춥니다."""
    found = set()
    for path in paths:
        for line in read(path).splitlines():
            if line.strip().startswith(("//", "*", "/*")):
                continue
            if path.suffix == ".swift":
                texts = literals(line, "\\(", ")")
            else:
                texts = [re.sub(r"\$\w+", "{}", text) for text in literals(line, "${", "}")]
            found |= {text for text in texts if re.search("[가-힣]", text)}
    return found


def test_settings() -> None:
    swift, kotlin = swift_settings(), kotlin_settings()
    assert len(swift) == 13 and all(options for _, _, options in swift), "고프로 설정 표를 읽지 못했습니다"
    assert swift == kotlin, "고프로 설정 표가 두 앱에서 다릅니다"


def test_action_modes() -> None:
    swift = action_modes(read(SHARED / "Model/Profile.swift"))
    kotlin = action_modes(read(KOTLIN / "GoProCatalog.kt"))
    assert len(swift) == 9, "액션 모드 표를 읽지 못했습니다"
    assert swift == kotlin, "액션 모드 표가 두 앱에서 다릅니다"


def test_board_address() -> None:
    lanes = re.findall(r'"([^"]+)", "([\d.]+)", "([^"]+)"\)', read(KOTLIN / "BoardLink.kt"))
    socket = read(SHARED / "Protocol/BoardSocket.swift")
    assert len(lanes) == 3, "보드 연결 방식 표를 읽지 못했습니다"
    for title, host, detail in lanes:
        assert f'"{title}"' in socket, f"아이폰 쪽에 없는 연결 방식: {title}"
        assert f'"{detail}"' in socket and f"{host}:81" in detail, f"보드 주소가 다릅니다: {title}"


def test_screen_text() -> None:
    swift = screen_text(sorted(SWIFT.rglob("*.swift"))) - ONLY_SWIFT
    kotlin = screen_text([p for p in sorted(KOTLIN.glob("*.kt")) if p.name not in TABLES]) - ONLY_KOTLIN
    kotlin = {t.removeprefix("● ") for t in kotlin}
    assert swift == kotlin, (
        f"화면 글이 다릅니다\n  아이폰만: {sorted(swift - kotlin)}\n  안드로이드만: {sorted(kotlin - swift)}"
    )


def test_board_only() -> None:
    """폰이 카메라에 직접 붙는 길이 다시 들어오지 않게 막습니다."""
    manifest = read(ANDROID / "AndroidManifest.xml")
    assert set(re.findall(r'uses-permission android:name="android\.permission\.(\w+)"', manifest)) == {
        "INTERNET",
        "ACCESS_NETWORK_STATE",
    }
    assert "Bluetooth" not in read(ROOT / "apple/Support/SmartControlGoPro-Info.plist")
    for path in [*SWIFT.rglob("*.swift"), *KOTLIN.glob("*.kt")]:
        for word in ("CoreBluetooth", "NEHotspot", "android.bluetooth", "WifiNetworkSpecifier", "10.5.5.9"):
            assert word not in read(path), f"{path.name}: {word}"


if __name__ == "__main__":
    for name, check in list(globals().items()):
        if name.startswith("test_"):
            check()
            print("통과", name)
