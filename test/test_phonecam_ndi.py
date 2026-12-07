#!/usr/bin/env python3
"""NDI≠제어 분리·소스이름·SDK Vendor 가드. soft/hard·「된다」 없음."""
from __future__ import annotations
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]


def main() -> int:
    proto = (ROOT / "apple/PhoneCam/PhoneCamProtocol.swift").read_text()
    assert "ndiQueueLabel" in proto
    assert 'ndiQueueLabel = "ronin.phonecam.ndi"' in proto
    assert "controlQueueLabel" in proto and "bleWriteQueueLabel" in proto
    assert proto.find("ndiQueueLabel") != proto.find("bleWriteQueueLabel")

    bridge = (ROOT / "apple/PhoneCam/PhoneCamNdiBridge.swift").read_text()
    assert "RoninPhoneCam" in bridge
    assert "ronin.phonecam.ndi" in bridge or "PhoneCamProto.ndiQueueLabel" in bridge
    assert "NWConnection" not in bridge
    assert "PhoneCamControlSocket" not in bridge
    assert "CBPeripheral" not in bridge
    assert "isolationNote" in bridge
    assert "startSending" in bridge and "startReceiving" in bridge

    native_h = (ROOT / "apple/PhoneCam/PhoneCamNdiNative.h").read_text()
    assert "PhoneCamNdi_sendCreate" in native_h
    assert "PhoneCamNdi_recvCaptureBGRA" in native_h

    native_mm = (ROOT / "apple/PhoneCam/PhoneCamNdiNative.mm").read_text()
    assert "RONIN_HAS_NDI_SDK" in native_mm
    assert "NDIlib_send_create" in native_mm
    assert "NDIlib_recv_capture_v2" in native_mm

    socket = (ROOT / "apple/PhoneCam/PhoneCamControlSocket.swift").read_text()
    assert "PhoneCamProto.controlQueueLabel" in socket or "ronin.phonecam.control" in socket
    assert "PhoneCamNdi_" not in socket

    ble = (ROOT / "apple/PhoneCam/PhoneCamBleGimbal.swift").read_text()
    assert "bleWriteQueueLabel" in ble
    assert "PhoneCamNdi_" not in ble

    pbx = (ROOT / "apple/RoninControl.xcodeproj/project.pbxproj").read_text()
    assert "RONIN_HAS_NDI_SDK=1" in pbx
    assert "-lndi_ios" in pbx
    assert "_ndi._tcp" in pbx
    assert "CURRENT_PROJECT_VERSION = 120" in pbx
    assert "CURRENT_PROJECT_VERSION = 2" in pbx

    fetch = (ROOT / "apple/Vendor/NDI/fetch-ndi-sdk.sh").read_text()
    assert "Install_NDI_SDK_v6_Apple.pkg" in fetch

    ignore = (ROOT / ".gitignore").read_text()
    assert "apple/Vendor/NDI/lib/" in ignore

    android = (
        ROOT / "android/PhoneCam/app/src/main/java/com/anyplan75/phonecam/NdiBridgeStub.kt"
    ).read_text()
    assert "RoninPhoneCam" in android or "NDIMobileCamera" in android
    assert "isolationNote" in android

    print("폰캠 NDI 분리·SDK 가드 시험 통과")
    return 0


if __name__ == "__main__":
    sys.exit(main())
