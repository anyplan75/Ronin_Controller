#!/usr/bin/env python3
"""아이폰 추적·OM4 요 소스를 Mac에서 그대로 컴파일해 검사. Mac이 아니면 건너뜀."""

from __future__ import annotations

import platform
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "apple" / "PhoneCam"
SOURCES = [
    "GimbalProtocolAdapter.swift",
    "DumlFrame.swift",
    "SubjectTrackingController.swift",
    "SubjectVisionTracker.swift",
]


def main() -> int:
    if platform.system() != "Darwin" or not shutil.which("swiftc"):
        print("test_ios_subject_lock: SKIP (Mac·swiftc 필요)")
        return 0
    with tempfile.TemporaryDirectory() as tmp:
        entry = Path(tmp) / "main.swift"
        shutil.copy(ROOT / "test" / "swift" / "subject_lock_main.swift", entry)
        exe = Path(tmp) / "subject_lock"
        subprocess.run(
            ["swiftc", "-O", "-o", str(exe), str(entry), *(str(APP / s) for s in SOURCES)],
            check=True,
        )
        return subprocess.run([str(exe)]).returncode


if __name__ == "__main__":
    raise SystemExit(main())
