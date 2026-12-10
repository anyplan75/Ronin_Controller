#!/usr/bin/env python3
"""recenter·mode·IP·마지막IP·deadman·NDI분리·블랙아웃·재연결경고. soft/hard·NDI SDK 없음."""

from __future__ import annotations

import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
PORT = 9091
LAST_HOST = "[로닌컨트롤]_phonecam_last_host"
LAST_PORT = "[로닌컨트롤]_phonecam_last_port"


def line(obj: dict) -> str:
    body = dict(obj)
    body.setdefault("v", 1)
    return json.dumps(body, separators=(",", ":")) + "\n"


def parse(raw: str) -> dict:
    return json.loads(raw.strip())


def parse_host_port(text: str) -> tuple[str | None, int]:
    trimmed = text.strip()
    if not trimmed:
        return None, PORT
    if ":" in trimmed:
        host, _, port_text = trimmed.rpartition(":")
        try:
            p = int(port_text)
        except ValueError:
            return trimmed, PORT
        if host and 0 < p < 65536:
            return host, p
    return trimmed, PORT


def main() -> int:
    recenter = parse(line({"op": "recenter", "ts": 1}))
    assert recenter["op"] == "recenter" and recenter["v"] == 1

    mode_fpv = parse(line({"op": "mode", "mode": 2, "ts": 2}))
    assert mode_fpv["op"] == "mode" and mode_fpv["mode"] == 2

    mode_lock = parse(line({"op": "mode", "mode": 0, "ts": 3}))
    assert mode_lock["mode"] == 0

    dead = parse(line({"op": "ctrl", "keys": {"pan": 0, "tilt": 0, "roll": 0}, "seq": 1, "ts": 4}))
    assert dead["keys"]["pan"] == 0 and dead["keys"]["tilt"] == 0 and dead["keys"]["roll"] == 0

    bo = parse(line({"op": "blackout", "on": True, "ts": 5}))
    assert bo["op"] == "blackout" and bo["on"] is True

    assert parse_host_port("192.168.10.50") == ("192.168.10.50", PORT)
    assert parse_host_port("192.168.10.50:9091") == ("192.168.10.50", 9091)
    assert parse_host_port(" 10.0.0.1:1234 ") == ("10.0.0.1", 1234)
    assert parse_host_port("") == (None, PORT)

    proto = (ROOT / "apple/PhoneCam/PhoneCamProtocol.swift").read_text()
    assert LAST_HOST in proto and LAST_PORT in proto
    assert "rttWarnMs" in proto and "rttBadMs" in proto
    assert "controlQueueLabel" in proto and "hostQueueLabel" in proto

    session = (ROOT / "apple/PhoneCam/PhoneCamSession.swift").read_text()
    for needle in (
        "connectFromDraft",
        "reconnectLast",
        "tryAutoReconnectLast",
        "startCommandPathSmoke",
        "parseHostPort",
        "linkWarn",
        "reconnectCount",
        "deadman",
    ):
        assert needle in session, needle

    screen = (ROOT / "apple/RoninControl/PhoneCamUI/PhoneCamControlScreen.swift").read_text()
    for needle in (
        "IP 직접",
        "마지막IP",
        "제자리",
        "Follow",
        "Lock",
        "FPV",
        "deadman",
        "자동재접속",
        "재연결",
        "블랙아웃",
        "tryAutoReconnectLast",
        "linkWarn",
    ):
        assert needle in screen, needle

    socket = (ROOT / "apple/PhoneCam/PhoneCamControlSocket.swift").read_text()
    assert "reconnectCount" in socket and "onReconnectCount" in socket
    assert "PhoneCamProto.controlQueueLabel" in socket
    assert "PhoneCamLatestQueue" in socket

    ndi = (ROOT / "apple/PhoneCam/PhoneCamNdiBridge.swift").read_text()
    assert "isolationNote" in ndi
    assert "ronin.phonecam.control" not in ndi  # NDI가 제어 큐 라벨을 쓰면 안 됨
    assert "NWConnection" not in ndi

    wake = (ROOT / "apple/PhoneCam/PhoneCamWakeLock.swift").read_text()
    assert "brightness" in wake and "송출유지" in wake

    duml = (ROOT / "apple/PhoneCam/DumlFrame.swift").read_text()
    assert "isRecenter" in duml and "modeValue" in duml
    assert "0xFE, 0x01" in duml

    android_wake = (
        ROOT / "android/PhoneCam/app/src/main/java/com/anyplan75/phonecam/WakeLockHelper.kt"
    ).read_text()
    assert "setBlackout" in android_wake and "송출유지" in android_wake

    android_ndi = (
        ROOT / "android/PhoneCam/app/src/main/java/com/anyplan75/phonecam/NdiBridge.kt"
    ).read_text()
    assert "ronin.phonecam.ndi" in android_ndi or "NDI_QUEUE" in android_ndi
    assert "System.loadLibrary" in android_ndi

    print("폰캠 명령·IP UI 시험 통과")
    return 0


if __name__ == "__main__":
    sys.exit(main())
