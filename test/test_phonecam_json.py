#!/usr/bin/env python3
"""폰캠 제어 JSON(v=1) Heartbeat·ctrl 자리 스모크. 네트워크 없음."""

import json
import sys


def line(obj: dict) -> str:
    obj = dict(obj)
    obj.setdefault("v", 1)
    return json.dumps(obj, separators=(",", ":")) + "\n"


def parse(raw: str) -> dict:
    return json.loads(raw.strip())


def main() -> int:
    ping = parse(line({"op": "ping", "ts": 1000}))
    assert ping["op"] == "ping" and ping["v"] == 1 and ping["ts"] == 1000

    pong = parse(line({"op": "pong", "ts": 1000, "serverTs": 1008, "batt": 86}))
    assert pong["op"] == "pong" and pong["ts"] == 1000 and pong["batt"] == 86
    rtt = pong["serverTs"] - pong["ts"]
    assert rtt == 8

    hello = parse(line({"op": "hello", "role": "controller", "ts": 1}))
    assert hello["role"] == "controller"

    ok = parse(
        line(
            {
                "op": "helloOk",
                "deviceId": "A1B2",
                "name": "무대폰",
                "ndiName": "RoninPhoneCam-A1B2",
                "gimbal": "OM5",
                "ble": "online",
                "ts": 2,
            }
        )
    )
    assert ok["ndiName"].startswith("RoninPhoneCam-")
    assert ok["gimbal"] == "OM5"

    ctrl = parse(line({"op": "ctrl", "keys": {"pan": 0.0, "tilt": 0.0, "roll": 0.0}, "seq": 1}))
    assert ctrl["keys"]["pan"] == 0.0  # deadman 0×3

    print("폰캠 JSON Heartbeat 스모크 통과")
    return 0


if __name__ == "__main__":
    sys.exit(main())
