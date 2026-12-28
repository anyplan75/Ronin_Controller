#!/usr/bin/env python3
"""Smart Control - LIGHT 의 아이폰 앱과 안드로이드 앱이 같은 표와 글을 쓰는지 검사합니다.

    python3 test/test_smart_light.py

파일의 글만 읽습니다. 보드나 조명에는 연결하지 않습니다.
"""

from __future__ import annotations

import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parents[1]
SWIFT = ROOT / "apple/SmartControlLight"
ANDROID = ROOT / "android/SmartControlLight/app/src/main"
KOTLIN = ANDROID / "java/com/anyplan75/smartcontrollight"

# 아이폰: 화면 읽기 기능이 읽는 이름.
ONLY_SWIFT = {"연결 방식"}
# 안드로이드: 저장 파일 이름.
ONLY_KOTLIN = {"[스마트조명]_설정"}


def read(path: pathlib.Path) -> str:
    return path.read_text(encoding="utf-8")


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


def test_board_address() -> None:
    lanes = re.findall(r'\w+\("(\w+)", "([^"]+)", "([\d.]+)", "([^"]+)"\)', read(KOTLIN / "BoardLink.kt"))
    swift = read(SWIFT / "Model/BoardLink.swift")
    assert [key for key, *_ in lanes] == ["lan", "ap"], "보드 연결 방식 표를 읽지 못했습니다"
    for _, title, host, detail in lanes:
        assert all(f'"{text}"' in swift for text in (title, host, detail)), f"아이폰과 다릅니다: {title}"
        assert f"{host}:82" in detail, f"보드 주소가 다릅니다: {title}"
    assert "static let port = 82" in swift and "const val PORT = 82" in read(KOTLIN / "BoardLink.kt")


def test_ranges() -> None:
    swift, kotlin = read(SWIFT / "Model/LightState.swift"), read(KOTLIN / "LightState.kt")
    for name, low, high in (("brightness", 0, 100), ("kelvin", 2700, 6500)):
        assert f"static let {name}Range = {low}...{high}" in swift, name
        assert f"val {name.upper()} = {low}..{high}" in kotlin, name


def test_names() -> None:
    plist = read(ROOT / "apple/Support/SmartControlLight-Info.plist")
    strings = read(ANDROID / "res/values/strings.xml")
    for apple, android in (("CFBundleDisplayName", "app_name"), ("SmartAppTitle", "app_title")):
        name = re.search(rf"<key>{apple}</key>\s*<string>([^<]+)</string>", plist)[1]
        assert f'<string name="{android}">{name}</string>' in strings, f"앱 이름이 다릅니다: {name}"


def test_screen_text() -> None:
    swift = screen_text(sorted(SWIFT.rglob("*.swift"))) - ONLY_SWIFT
    kotlin = screen_text(sorted(KOTLIN.glob("*.kt"))) - ONLY_KOTLIN
    assert swift == kotlin, (
        f"화면 글이 다릅니다\n  아이폰만: {sorted(swift - kotlin)}\n  안드로이드만: {sorted(kotlin - swift)}"
    )


def test_board_only() -> None:
    """폰이 조명에 직접 붙는 길이 다시 들어오지 않게 막습니다."""
    manifest = read(ANDROID / "AndroidManifest.xml")
    assert set(re.findall(r'uses-permission android:name="android\.permission\.(\w+)"', manifest)) == {
        "INTERNET",
        "ACCESS_NETWORK_STATE",
    }
    assert "Bluetooth" not in read(ROOT / "apple/Support/SmartControlLight-Info.plist")
    for path in [*SWIFT.rglob("*.swift"), *KOTLIN.glob("*.kt")]:
        for word in ("CoreBluetooth", "NEHotspot", "android.bluetooth", "WifiNetworkSpecifier"):
            assert word not in read(path), f"{path.name}: {word}"


if __name__ == "__main__":
    for name, check in list(globals().items()):
        if name.startswith("test_"):
            check()
            print("통과", name)
