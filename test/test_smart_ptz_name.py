#!/usr/bin/env python3
"""Smart Control - PTZ: 보이는 이름은 새 이름, 설치·저장·통신에 쓰는 이름은 예전 그대로인지 검사."""

from __future__ import annotations

import plistlib
import re
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TITLE = "Smart Control - PTZ"
ICON = "Smart PTZ"
ANDROID = ROOT / "android/MobileControl/app"
IOS = ROOT / "apple/PTZMobileControl"


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def strings(source_set: str) -> dict[str, str]:
    root = ET.parse(ANDROID / f"src/{source_set}/res/values/strings.xml").getroot()
    return {e.get("name"): e.text for e in root}


def main() -> int:
    plist = plistlib.loads((ROOT / "apple/Support/PTZMobileControl-Info.plist").read_bytes())
    assert plist["CFBundleDisplayName"] == ICON
    assert plist["SmartAppTitle"] == TITLE
    assert plist["NSBonjourServices"] == ["_ronin-phonecam._tcp", "_ndi._tcp"]

    project = read(ROOT / "apple/RoninControl.xcodeproj/project.pbxproj")
    assert project.count(f'INFOPLIST_KEY_CFBundleDisplayName = "{ICON}";') == 2
    assert project.count("PRODUCT_BUNDLE_IDENTIFIER = com.anyplan75.PTZMobileControl;") == 2
    assert project.count("PRODUCT_NAME = PTZMobileControl;") == 2
    assert f'CFBundleName = "{ICON}";' in read(IOS / "ko.lproj/InfoPlist.strings")

    assert strings("ptz") == {"app_name": ICON, "app_title": TITLE, "app_title_phone": TITLE}
    # 같은 코드를 쓰는 osmo 앱의 이름은 이 변경으로 달라지지 않는다.
    assert {**strings("main"), **strings("osmo")} == {
        "app_name": "NDI Mobile Control",
        "app_title": "NDI Mobile Control",
        "app_title_phone": "NDI Control",
    }
    assert 'applicationId = "com.anyplan75.ptzmobilecontrol"' in read(ANDROID / "build.gradle.kts")

    # 저장 키, 열쇠고리 이름, 기기 찾기 이름표
    for path, keys in {
        IOS / "NdiPlaceStore.swift": ["[로닌컨트롤]_ptz_ctrl_places_v1", "[로닌컨트롤]_ptz_ctrl_place_current"],
        IOS / "NdiClaimBus.swift": ["[로닌컨트롤]_ptz_ctrl_session_id", "[로닌컨트롤]_ptz_ctrl_session_name"],
        IOS / "NdiControlSlotModel.swift": ["[로닌컨트롤]_ptz_ctrl_drive_"],
        ROOT / "apple/PhoneCam/OnvifStream.swift": ['"PTZMobileControl.ptz"'],
    }.items():
        for key in keys:
            assert key in read(path), f"{path.name}: {key}"

    # 화면 제목이 통신·저장 코드로 새어 들어가지 않게
    for path in [*IOS.glob("*.swift"), *(ROOT / "apple/PhoneCam").glob("*.swift")]:
        if path.name not in ("PTZMobileControlApp.swift", "NdiControlRootView.swift"):
            assert "SmartAppName" not in read(path), path.name
    for path in [*IOS.glob("*.swift"), *ANDROID.glob("src/*/java/**/*.kt")]:
        old = re.findall(r'"(?:NDI|PTZ) (?:Mobile )?Control"', read(path))
        assert not old, f"{path.name}: 예전 제목이 남음"

    print("test_smart_ptz_name: OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
