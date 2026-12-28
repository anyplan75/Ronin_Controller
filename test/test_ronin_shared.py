#!/usr/bin/env python3
"""RoninControl 과 Smart Control - RONIN 이 함께 쓰는 각도·펌웨어 규칙을 봅니다. 맥에서만 돌고 장비에는 연결하지 않습니다."""
from __future__ import annotations
import pathlib, re, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
APP = ROOT / "apple/RoninControl"


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def source_errors() -> list[str]:
    errors = []
    bundled = re.search(r'static let c3 = "([\d.]+)"', read("apple/RoninControl/Protocol/BoardFirmware.swift")).group(1)
    built = set(re.findall(r'\[env:(?:esp32-c3|c3-rmsid)\][^\[]*?FW_VERSION=\\"([\d.]+)\\"', read("esp32-c3/platformio.ini"), re.S))
    if built != {bundled}:
        errors.append(f"앱 버전 {bundled} 와 펌웨어 빌드 버전 {built} 이 다릅니다.")
    for name in ("firmware-c3-oled", "firmware-c3-rmsid"):
        if bundled.encode() + b"\0" not in (APP / f"Firmware/{name}.bin").read_bytes():
            errors.append(f"{name}.bin 안의 버전이 {bundled} 가 아닙니다.")

    # 연결만으로 보드에 펌웨어를 올리는 길이 없어야 합니다.
    swift = {p: p.read_text(encoding="utf-8") for p in (ROOT / "apple").rglob("*.swift")}
    if any("ensureOnConnect" in text or "maybeStartOta" in text for text in swift.values()):
        errors.append("연결할 때 펌웨어를 올리는 코드가 남아 있습니다.")
    callers = sorted(p.name for p, text in swift.items() if "BoardOta.raise(" in text)
    if callers != ["BoardFirmwareRow.swift"]:
        errors.append(f"펌웨어를 올리는 곳은 확인 단추 한 곳이어야 합니다: {callers}")
    uploads = sorted(p.name for p, text in swift.items() if re.search(r'path: "/update"', text) and "80" in text)
    if uploads != ["BoardOta.swift"]:
        errors.append(f"/update 를 부르는 파일: {uploads}")

    # 요 부호는 앱에서는 RoninRollSign 한 곳, 1.0.111 부터 펌웨어에는 없습니다.
    if re.search(r"BOARD_SLOT_RMSID\)\s*\n\s*(?:roll\w*|rollDeg|rollDps)\s*=\s*-", read("esp32-c3/src/ronin_ble.cpp")):
        errors.append("펌웨어에 SC 요를 뒤집는 곳이 남아 있습니다.")
    flips = [p.name for p, text in swift.items() if re.search(r"rmsid[^\n]*-roll", text)]
    if flips != ["BoardFirmware.swift"]:
        errors.append(f"앱에서 요를 뒤집는 파일: {flips}")
    return errors


def main() -> int:
    errors = source_errors()
    for text in errors:
        print("FAIL", text)
    with tempfile.TemporaryDirectory() as tmp:
        exe = pathlib.Path(tmp) / "cases"
        subprocess.run(
            ["xcrun", "swiftc", "-parse-as-library", "-o", str(exe), str(APP / "Model/RoninAngleKeeper.swift"),
             str(APP / "Protocol/BoardFirmware.swift"), str(ROOT / "test/ronin_shared_cases.swift")],
            check=True,
        )
        ran = subprocess.run([str(exe), str(ROOT / "test/fixtures/ronin_notify.txt")])
    return 1 if errors or ran.returncode else 0


if __name__ == "__main__":
    sys.exit(main())
