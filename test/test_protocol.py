#!/usr/bin/env python3
"""프레임 시험과, 쓰지 않기로 한 블루투스 번호가 명령으로 들어가지 않았는지 확인합니다."""

import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]


def run(compiler_args, binary, label):
    subprocess.check_call(compiler_args)
    out = subprocess.check_output([binary], text=True)
    print(out.strip())
    if label not in out:
        raise SystemExit(f"{label} 결과가 없습니다")


def main():
    run(
        ["g++", "-std=c++17", "-Wall", "-Wextra", "-o", "/tmp/test_sync", "test/test_sync_schedule.cpp"],
        "/tmp/test_sync",
        "동기 시각 계산 통과",
    )
    run(
        ["g++", "-std=c++17", "-Wall", "-Wextra", "-o", "/tmp/test_gopro_frame", "test/test_gopro_frame.cpp"],
        "/tmp/test_gopro_frame",
        "고프로 프레임 통과",
    )
    run(
        [
            "g++",
            "-std=c++17",
            "-Wall",
            "-Wextra",
            "-o",
            "/tmp/test_duml_frame",
            "test/test_duml_frame.cpp",
        ],
        "/tmp/test_duml_frame",
        "DUML 프레임 통과",
    )

    duml_swift = (ROOT / "apple/PhoneCam/DumlFrame.swift").read_text()
    for needle in ("0x55", "0x77", "0x3692", "cmdId: 0x01", "0xFE, 0x01"):
        if needle not in duml_swift:
            raise SystemExit(f"앱 DumlFrame에 {needle} 가 없습니다")

    android_duml = (
        ROOT / "android/PhoneCam/app/src/main/java/com/anyplan75/phonecam/DumlFrame.kt"
    ).read_text()
    for needle in ("0x55", "0x77", "0x3692", "0x04", "0x01"):
        if needle not in android_duml:
            raise SystemExit(f"Android DumlFrame에 {needle} 가 없습니다")

    json_smoke = subprocess.check_output(
        [sys.executable, str(ROOT / "test/test_phonecam_json.py")],
        text=True,
        cwd=str(ROOT),
    )
    print(json_smoke.strip())
    if "폰캠 JSON Heartbeat 스모크 통과" not in json_smoke:
        raise SystemExit("폰캠 JSON 스모크 결과가 없습니다")

    stick_smoke = subprocess.check_output(
        [sys.executable, str(ROOT / "test/test_phonecam_stick_path.py")],
        text=True,
        cwd=str(ROOT),
    )
    print(stick_smoke.strip())
    if "폰캠 Stick경로(LVW→DUML축) 통과" not in stick_smoke:
        raise SystemExit("폰캠 Stick경로 스모크 결과가 없습니다")

    if "stickAxes" not in duml_swift:
        raise SystemExit("앱 DumlFrame.stickAxes 가 없습니다")
    if "enableLoopback" not in (ROOT / "apple/PhoneCam/PhoneCamBleGimbal.swift").read_text():
        raise SystemExit("PhoneCamBleGimbal.enableLoopback 가 없습니다")
    if "startStickPathSmoke" not in (ROOT / "apple/PhoneCam/PhoneCamSession.swift").read_text():
        raise SystemExit("PhoneCamSession.startStickPathSmoke 가 없습니다")

    cmd_smoke = subprocess.check_output(
        [sys.executable, str(ROOT / "test/test_phonecam_commands.py")],
        text=True,
        cwd=str(ROOT),
    )
    print(cmd_smoke.strip())
    if "폰캠 명령·IP UI 시험 통과" not in cmd_smoke:
        raise SystemExit("폰캠 명령·IP UI 시험 결과가 없습니다")
    session_swift = (ROOT / "apple/PhoneCam/PhoneCamSession.swift").read_text()
    if "connectFromDraft" not in session_swift or "startCommandPathSmoke" not in session_swift:
        raise SystemExit("PhoneCamSession 명령·IP UI 가 없습니다")
    if "isRecenter" not in duml_swift or "modeValue" not in duml_swift:
        raise SystemExit("DumlFrame.isRecenter/modeValue 가 없습니다")

    ops_smoke = subprocess.check_output(
        [sys.executable, str(ROOT / "test/test_phonecam_ops.py")],
        text=True, cwd=str(ROOT),
    )
    print(ops_smoke.strip())
    if "폰캠 운영" not in ops_smoke:
        raise SystemExit("폰캠 운영 시험 결과가 없습니다")

    ndi_smoke = subprocess.check_output(
        [sys.executable, str(ROOT / "test/test_phonecam_ndi.py")],
        text=True,
        cwd=str(ROOT),
    )
    print(ndi_smoke.strip())
    if "폰캠 NDI" not in ndi_smoke:
        raise SystemExit("폰캠 NDI 시험 결과가 없습니다")

    if "statusQuery" not in duml_swift:
        raise SystemExit("DumlFrame.statusQuery 가 없습니다")

    swift = (ROOT / "apple/RoninControl/Protocol/DjiRFrame.swift").read_text()
    hex_line = "aa1b000100000000050057ee1d04000033ff0a01473936f4fae1d0"
    if hex_line not in swift:
        raise SystemExit("오즈모 공식 예시 프레임이 앱에 없습니다")

    profile = (ROOT / "apple/RoninControl/Model/Profile.swift").read_text()
    if "goproAction5" not in profile:
        raise SystemExit("액션 5 프로 장치 종류가 없습니다")

    banned_dirs = [ROOT / "src", ROOT / "apple"]
    for folder in banned_dirs:
        for path in folder.rglob("*"):
            if not path.is_file():
                continue
            if path.suffix.lower() not in {".swift", ".cpp", ".h", ".hpp", ".ino"}:
                continue
            text = path.read_text(errors="replace")
            if "FFE0" in text or "FFE1" in text:
                if "쓰지 않습니다" in text or "아닙니다" in text:
                    continue
                raise SystemExit(f"금지된 BLE 번호가 명령에 있습니다: {path}")
            if "0x03, 0x01, 0x01, 0x01" in text or "{0x03,0x01,0x01,0x01}" in text:
                raise SystemExit(f"옛 셔터 바이트가 있습니다: {path}")
    print("프로토콜 검사 통과")


if __name__ == "__main__":
    sys.exit(main())
