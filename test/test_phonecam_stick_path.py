#!/usr/bin/env python3
"""
조이스틱 Latest-Wins → DUML stick/deadman 경로 시뮬(네트워크·NDI·soft/hard 없음).
축 숫자는 dji_duml.h / DumlFrame 과 동일: center=1024, ±27°/s→Δ±400.
"""

from __future__ import annotations

import sys


def clamp_unit(v: float) -> float:
    return max(-1.0, min(1.0, v))


def to_axis(dps: float) -> int:
    t = dps / 27.0
    t = max(-1.0, min(1.0, t))
    v = int(round(1024.0 + t * 400.0))
    return max(364, min(1684, v))


def clamp_stick(pan: float, tilt: float, roll: float, max_dps: float = 27.0):
    return (
        clamp_unit(pan) * max_dps,
        clamp_unit(tilt) * max_dps,
        clamp_unit(roll) * max_dps,
    )


class LatestWins:
    def __init__(self) -> None:
        self.pending: dict[str, float] = {}
        self.seq = 0

    def merge(self, keys: dict[str, float]) -> None:
        self.pending.update(keys)
        self.seq += 1

    def take(self) -> tuple[dict[str, float], int] | None:
        if not self.pending:
            return None
        snap = dict(self.pending)
        self.pending.clear()
        return snap, self.seq


def apply_to_axes(q: LatestWins) -> tuple[int, int, int, int] | None:
    got = q.take()
    if got is None:
        return None
    keys, seq = got
    pan_dps, tilt_dps, roll_dps = clamp_stick(
        float(keys.get("pan", 0)),
        float(keys.get("tilt", 0)),
        float(keys.get("roll", 0)),
    )
    # DumlFrame stick 칸: tilt=pitch, roll=요, pan=팬
    return to_axis(tilt_dps), to_axis(roll_dps), to_axis(pan_dps), seq


def main() -> int:
    q = LatestWins()
    # 적체: 옛 값 버리고 최신만
    q.merge({"pan": 0.2, "tilt": 0.0, "roll": 0.0})
    q.merge({"pan": 1.0, "tilt": 0.0, "roll": 0.0})
    axes = apply_to_axes(q)
    assert axes is not None
    tilt, roll, pan, seq = axes
    assert pan == 1424 and tilt == 1024 and roll == 1024, (tilt, roll, pan)
    assert seq == 2

    # deadman 0×3
    q.merge({"pan": 0.0, "tilt": 0.0, "roll": 0.0})
    axes = apply_to_axes(q)
    assert axes is not None
    tilt, roll, pan, _ = axes
    assert pan == 1024 and tilt == 1024 and roll == 1024, (tilt, roll, pan)

    # take 후 비어 있음
    assert apply_to_axes(q) is None

    print("폰캠 Stick경로(LVW→DUML축) 통과")
    return 0


if __name__ == "__main__":
    sys.exit(main())
