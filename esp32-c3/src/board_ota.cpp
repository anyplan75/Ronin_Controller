#include "board_ota.h"

#include <Update.h>
#include <WebServer.h>
#include <WiFi.h>

#include "board_slot.h"

// ArduinoOTA(mDNS) 빼고 HTTP /update 만 — 플래시 절약. USB 비상 플래시는 그대로.

static WebServer http(80);
static bool started = false;

static void handleUpdate() {
  HTTPUpload& upload = http.upload();
  if (upload.status == UPLOAD_FILE_START) {
    if (!Update.begin(UPDATE_SIZE_UNKNOWN)) Update.printError(Serial);
  } else if (upload.status == UPLOAD_FILE_WRITE) {
    if (Update.write(upload.buf, upload.currentSize) != upload.currentSize) Update.printError(Serial);
  } else if (upload.status == UPLOAD_FILE_END) {
    if (!Update.end(true)) Update.printError(Serial);
  }
}

/// 랜(STA)뿐 아니라 SoftAP만 떠 있어도 /version·/update 를 엽니다.
/// SoftAP만 살아 있는 보드를 랜으로 되돌리거나 비상 OTA 할 때 필요합니다.
static bool otaNetReady() {
  if (WiFi.status() == WL_CONNECTED) return true;
  const wifi_mode_t mode = WiFi.getMode();
  if (mode == WIFI_AP || mode == WIFI_AP_STA) {
    const IPAddress ap = WiFi.softAPIP();
    if (ap != IPAddress((uint32_t)0)) return true;
  }
  return false;
}

void boardOtaBegin(const char* /*hostname*/) {
  if (!otaNetReady()) return;
  if (started) return;

  http.on("/version", HTTP_GET, []() {
    // SoftAP 실제 SSID도 같이 보내 폰·시리얼과 맞춰 봅니다(맥 SoftAP 붙지 않음).
    String body = String("{\"fw\":\"") + FW_VERSION + "\",\"slot\":\"" + slotId(kDefaultSlot) +
                  "\",\"softAp\":\"" + slotSoftApName(kDefaultSlot) + "\",\"softApLive\":\"" +
                  WiFi.softAPSSID() + "\",\"wifiMode\":" + String((int)WiFi.getMode()) + "}";
    http.send(200, "application/json", body);
  });
  http.on("/update", HTTP_GET, []() {
    http.send(200, "text/html",
              "<html><body><h1>Ronin OTA</h1>"
              "<form method='POST' enctype='multipart/form-data'>"
              "<input type='file' name='update'><input type='submit' value='Upload'>"
              "</form></body></html>");
  });
  http.on(
      "/update", HTTP_POST,
      []() {
        http.sendHeader("Connection", "close");
        http.send(200, "text/plain", Update.hasError() ? "fail" : "ok");
        delay(200);
        if (!Update.hasError()) ESP.restart();
      },
      handleUpdate);
  http.begin();
  started = true;
}

void boardOtaLoop() {
  if (!started) {
    if (otaNetReady()) boardOtaBegin("Ronin-Board");
    return;
  }
  http.handleClient();
}
