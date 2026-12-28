# 보드 펌웨어 (앱 와이파이 OTA)

앱은 연결만으로 여기 bin 을 올리지 않습니다. RoninControl 의 로닌·조명 설정에서 「펌웨어 … 로 올리기」를 누르고 확인하면, 보드의 `/version` 을 다시 읽어 더 옛 버전일 때만 `http://보드/update` 로 올립니다. 같거나 새 버전이면 올리지 않습니다.

SoftAP·BLE 표시명: **C3OLED-RS2** / **C3-SC** / **S3-Ulanzi** / **Olimax-GoPro**.

| 파일 | 슬롯 | 빌드 | fw | SoftAP |
| --- | --- | --- | --- | --- |
| `firmware-c3-oled.bin` | oled | `c3-oled` | **1.0.112** | C3OLED-RS2 |
| `firmware-c3-rmsid.bin` | rmsid | `c3-rmsid` | **1.0.112** | C3-SC |
| `firmware-s3-light.bin` | s3 | `s3-light` | **1.0.90** | S3-Ulanzi |

올리멕스 허브도 C3·S3와 같이 와이파이 HTTP OTA(`http://192.168.10.151/update`, `/version`)를 씁니다. USB는 최초·비상만. bin은 `Firmware/firmware-olimex-hub-1.0.64.bin`(SoftAP **Olimax-GoPro**) 입니다.

```bash
# 예: curl raw (브랜치 tip)
BASE=https://raw.githubusercontent.com/anyplan75/Ronin_Controller/cursor/softap-board-names-3653/apple/RoninControl/Firmware
curl -fsSL -o firmware-s3-light.bin "$BASE/firmware-s3-light.bin"
curl -fsS "http://192.168.10.153:80/update" -F "update=@firmware-s3-light.bin"

HUB=https://raw.githubusercontent.com/anyplan75/Ronin_Controller/cursor/softap-board-names-3653/Firmware
curl -fsSL -o firmware-olimex-hub-1.0.64.bin "$HUB/firmware-olimex-hub-1.0.64.bin"
curl -fsS "http://192.168.10.151:80/update" -F "update=@firmware-olimex-hub-1.0.64.bin"
```
