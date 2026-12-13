#!/usr/bin/env python3
"""피사체 추적 PD·데드존·유실·정지 버스트(앱 SubjectTrackingController와 같은 규칙)."""

from __future__ import annotations


class Controller:
    LOST = 1.5
    STOP_N = 3

    def __init__(self, deadzone=0.07, p=1.6, d=0.35, ema=0.35, max_sp=0.55, zoom=1.0, inv_x=False):
        self.deadzone = deadzone
        self.p = p
        self.d = d
        self.ema = ema
        self.max_sp = max_sp
        self.zoom = max(1.0, zoom)
        self.inv_x = inv_x
        self.phase = "idle"
        self.ema_yaw = 0.0
        self.ema_pitch = 0.0
        self.prev = None
        self.last_seen = None
        self.stop_left = 0

    def start(self):
        self.phase = "hunting"
        self.ema_yaw = self.ema_pitch = 0.0
        self.prev = None
        self.last_seen = None
        self.stop_left = 0

    def request_stop(self):
        self.stop_left = self.STOP_N
        self.phase = "stopping"
        self.ema_yaw = self.ema_pitch = 0.0
        return 0.0, 0.0, self.phase

    def update(self, cx, cy, t, dt=1 / 18):
        if self.stop_left > 0:
            self.stop_left -= 1
            self.phase = "idle" if self.stop_left <= 0 else "stopping"
            return 0.0, 0.0, self.phase
        if self.phase == "idle":
            return 0.0, 0.0, self.phase
        if cx is not None:
            self.last_seen = t
            self.phase = "locked"
            err_x = cx - 0.5
            err_y = cy - 0.5
            if abs(err_x) < self.deadzone:
                err_x = 0.0
            if abs(err_y) < self.deadzone:
                err_y = 0.0
            if self.prev is None:
                d_x = d_y = 0.0
            else:
                d_x = (err_x - self.prev[0]) / dt
                d_y = (err_y - self.prev[1]) / dt
            self.prev = (err_x, err_y)
            yaw = self.p * err_x + self.d * d_x
            pitch = self.p * err_y + self.d * d_y
            if self.inv_x:
                yaw = -yaw
            cap = self.max_sp / self.zoom
            yaw = max(-cap, min(cap, yaw))
            pitch = max(-cap, min(cap, pitch))
            a = self.ema
            self.ema_yaw = a * self.ema_yaw + (1 - a) * yaw
            self.ema_pitch = a * self.ema_pitch + (1 - a) * pitch
            return self.ema_yaw, self.ema_pitch, self.phase
        if self.last_seen is None:
            self.phase = "hunting"
            return 0.0, 0.0, self.phase
        if t - self.last_seen < self.LOST:
            self.phase = "searching"
            return 0.0, 0.0, self.phase
        return self.request_stop()


def main() -> int:
    c = Controller(deadzone=0.07, ema=0.0, p=1.0, d=0.0)
    c.start()
    y, p, ph = c.update(0.52, 0.5, 1.0)
    assert y == 0 and p == 0 and ph == "locked"

    c = Controller(deadzone=0.02, ema=0.0, p=1.0, d=0.0, max_sp=1.0)
    c.start()
    y, _, ph = c.update(0.8, 0.5, 1.0)
    assert y > 0.2 and ph == "locked"

    c = Controller(deadzone=0.0, ema=0.0, p=10.0, d=0.0, max_sp=0.6, zoom=3.0)
    c.start()
    y, _, _ = c.update(1.0, 0.5, 1.0)
    assert abs(abs(y) - 0.2) < 1e-6

    c = Controller()
    c.start()
    c.update(0.6, 0.5, 1.0)
    _, _, ph = c.update(None, None, 1.4)
    assert ph == "searching"
    _, _, ph = c.update(None, None, 2.6)
    assert ph == "stopping"
    for _ in range(Controller.STOP_N):
        _, _, ph = c.update(None, None, 3.0)
    assert ph == "idle"
    print("test_subject_tracking: OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
