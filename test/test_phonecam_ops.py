#!/usr/bin/env python3
"""BLE 40ms·핸드셰이크·패닉·오버레이·NDI Mobile Camera 분리. soft/hard·NDI SDK 없음."""
from __future__ import annotations
import json, pathlib, sys
ROOT = pathlib.Path(__file__).resolve().parents[1]

def line(obj):
    body=dict(obj); body.setdefault("v",1)
    return json.dumps(body, separators=(",", ":"))+"\n"

def main():
    assert json.loads(line({"op":"panic","ts":1}).strip())["op"]=="panic"
    proto=(ROOT/"apple/PhoneCam/PhoneCamProtocol.swift").read_text()
    assert "bleWriteQueueLabel" in proto and "ndiQueueLabel" in proto
    assert "bleConnectFailRefreshLimit" in proto and "static func panic" in proto
    ble=(ROOT/"apple/PhoneCam/PhoneCamBleGimbal.swift").read_text()
    assert "panicStop" in ble and "tickWriteLocked" in ble and "registerConnectFail" in ble
    ss=ble.split("func setStick",1)[1].split("func deadman",1)[0]
    assert "writeValue" not in ss and "emitStickFrame" not in ss
    ndi=(ROOT/"apple/PhoneCam/PhoneCamNdiBridge.swift").read_text()
    assert "NDI Mobile Camera" in ndi and "ronin.phonecam.blewrite" not in ndi
    ad=(ROOT/"apple/PhoneCam/GimbalProtocolAdapter.swift").read_text()
    hs=ad.split("commonHandshake",1)[1].split("func clampStick",1)[0]
    assert hs.find("statusQuery") < hs.find("wake") < hs.find("keepalive")
    screen=(ROOT/"apple/RoninControl/PhoneCamUI/PhoneCamControlScreen.swift").read_text()
    assert "긴급정지" in screen and "카메라 오버레이" in screen
    host_app=(ROOT/"apple/NDIMobileCamera/NDIMobileCameraApp.swift").read_text()
    assert "@main" in host_app
    pbx=(ROOT/"apple/RoninControl.xcodeproj/project.pbxproj").read_text()
    assert "com.anyplan75.NDIMobileCamera" in pbx
    assert "com.anyplan75.RoninControl" in pbx
    assert 'INFOPLIST_KEY_CFBundleDisplayName = "NDI Mobile Camera"' in pbx
    strings=(ROOT/"android/PhoneCam/app/src/main/res/values/strings.xml").read_text()
    assert "NDI Mobile Camera" in strings
    man=(ROOT/"android/PhoneCam/app/src/main/AndroidManifest.xml").read_text()
    assert "@string/app_name" in man and "BLUETOOTH_SCAN" in man
    android_ble=(ROOT/"android/PhoneCam/app/src/main/java/com/anyplan75/phonecam/BleGimbal.kt").read_text()
    assert "BLE_WRITE_INTERVAL_MS" in (ROOT/"android/PhoneCam/app/src/main/java/com/anyplan75/phonecam/PhoneCamProto.kt").read_text()
    assert "FFF0" in android_ble and "panicStop" in android_ble and "registerConnectFail" in android_ble
    host=(ROOT/"android/PhoneCam/app/src/main/java/com/anyplan75/phonecam/ControlHost.kt").read_text()
    assert "CONTROL_PORT" in (ROOT/"android/PhoneCam/app/src/main/java/com/anyplan75/phonecam/PhoneCamProto.kt").read_text()
    assert "ServerSocket" in host and "helloOk" in host
    print("폰캠 운영(스로틀·핸드셰이크·패닉·NDI Mobile Camera) 시험 통과")
    return 0
if __name__=="__main__":
    sys.exit(main())
