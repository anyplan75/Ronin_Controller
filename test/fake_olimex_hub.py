#!/usr/bin/env python3
"""올리맥스 고프로 허브(src/olimex_hub/main.cpp)를 흉내 내는 가짜 보드.

이 컴퓨터 안(127.0.0.1)에서만 열리고, 블루투스나 실제 카메라는 전혀 쓰지 않습니다.
큐 합치기, 한 번에 한 명령, 스캔에서 빠지면 녹화 기억을 잃는 것까지 펌웨어와 같게 합니다.

    python3 test/fake_olimex_hub.py --port 8181

표준 출력: 첫 줄은 {"port": N}, 그다음은 받은 명령 한 줄씩.
보드가 카메라에 썼을 값은 {"wrote": "<id> 셔터 1"}, {"wrote": "<id> 91=3"} 처럼 쓴 순서대로 나옵니다.
표준 입력(한 줄에 JSON 하나)으로 상황을 바꿉니다.
    {"hide": ["id"]} {"show": ["id"]}   스캔에서 빼기·넣기
    {"fail": ["id"]} {"heal": ["id"]}   카메라가 붙지 않게 하기·되돌리기
    {"ledFail": ["id"]} {"ledHeal": ["id"]}   LED 명령만 실패하게 하기·되돌리기
    {"drop": true}                      모든 연결 끊기
    {"mute": true}                      연결은 둔 채 아무 답도 하지 않기
"""
import argparse
import base64
import hashlib
import json
import socket
import struct
import sys
import threading
import time

CAMERAS = [
    {"id": "d4:32:60:aa:00:01", "name": "GoPro 4821", "kind": "gopro", "ble": "FEA6"},
    {"id": "d4:32:60:aa:00:02", "name": "GoPro 7730", "kind": "gopro", "ble": "FEA6"},
    {"id": "e0:7a:34:bb:00:03", "name": "OsmoAction5Pro-5C2A", "kind": "osmo", "ble": "FFF0"},
    {"id": "d4:32:60:aa:00:04", "name": "GoPro 1150", "kind": "gopro", "ble": "FEA6"},
]


class Hub:
    def __init__(self, args):
        self.args = args
        self.lock = threading.RLock()
        self.clients = []
        self.near = {row["id"]: dict(row) for row in CAMERAS[: args.cameras]}
        self.hidden = set(args.hide)
        self.failing = set(args.fail)
        self.led_failing = set(args.led_fail)
        self.held = ""
        self.live = []
        self.jobs = []
        self.wake = threading.Event()
        self.mute = False
        self.scan()

    def scan(self):
        with self.lock:
            old = {row["id"]: row["recording"] for row in self.live}
            self.live = [
                {**row, "recording": old.get(key, False)}
                for key, row in self.near.items() if key not in self.hidden
            ]
        self.publish()

    def status(self):
        with self.lock:
            return {
                "cameras": self.live, "recording": sum(row["recording"] for row in self.live),
                "wifiHost": "127.0.0.1", "host": "127.0.0.1", "port": self.args.port, "fw": "fake-hub",
                "wifiMac": "02:00:00:00:00:01", "ethMac": "02:00:00:00:00:02", "apMac": "02:00:00:00:00:03",
            }

    def publish(self):
        self.send_all(self.status())

    def send_all(self, message):
        if self.mute:
            return
        with self.lock:
            clients = list(self.clients)
        for client in clients:
            write_frame(client, 1, json.dumps(message, ensure_ascii=False).encode())

    def find(self, key):
        return next((row for row in self.live if row["id"] == key), None)

    def enqueue(self, key, name, ble, kind, start=False, led=False, setting=0, option=0):
        if not key:
            return
        with self.lock:
            row = self.find(key)
            job = {
                "id": key, "name": name or (row["name"] if row else ""),
                "ble": ble or (row["ble"] if row else "FEA6"), "kind": kind,
                "start": start, "led": led, "setting": setting, "option": option,
            }
            for at, old in enumerate(self.jobs):
                if old["id"] == key and old["kind"] == kind:
                    self.jobs[at] = job
                    return
            if len(self.jobs) >= 8:
                self.jobs.pop(0)
            self.jobs.append(job)
        self.wake.set()

    def handle(self, text):
        try:
            doc = json.loads(text)
        except ValueError:
            return
        op = doc.get("op")
        if op == "ping":
            return
        print(json.dumps(doc, ensure_ascii=False, sort_keys=True), flush=True)
        key, name, ble = doc.get("id", ""), doc.get("name", ""), doc.get("ble", "")
        start = bool(doc.get("start", False))
        led = bool(doc.get("tally", start))
        if op == "record-one":
            self.enqueue(key, name, ble, "record", start, led)
        elif op == "record":
            for item in doc.get("ids") or [row["id"] for row in self.live]:
                self.enqueue(item, "", "", "record", start, led)
        elif op == "tally":
            self.enqueue(key, name, ble, "tally", bool(doc.get("on", False)), True)
        elif op == "camera":
            option = int(doc.get("value", "0"))
            if ble == "FFF0":
                self.enqueue(key, name, ble, "setting", option=option)
            else:
                setting = int(doc.get("setting", "0"))
                if setting <= 0 or option < 0:
                    self.send_all({"tally": {"note": "고프로 설정 번호가 없습니다. 보내지 않았습니다."}})
                    return
                self.enqueue(key, name, ble, "setting", setting=setting, option=option)

    def run_jobs(self):
        next_scan = time.monotonic() + self.args.scan
        while True:
            self.wake.wait(max(0.01, next_scan - time.monotonic()))
            with self.lock:
                # 펌웨어의 pickJobIndex 처럼, 이미 붙어 있는 카메라의 명령을 먼저 합니다.
                at = next((at for at, old in enumerate(self.jobs) if old["id"] == self.held), 0)
                job = self.jobs.pop(at) if self.jobs else None
                if job is None:
                    self.wake.clear()
            if job is not None:
                self.run(job)
            elif time.monotonic() >= next_scan:
                self.scan()
                next_scan = time.monotonic() + self.args.scan

    def wrote(self, job, what):
        print(json.dumps({"wrote": f"{job['id']} {what}"}, ensure_ascii=False), flush=True)

    def run(self, job):
        away = job["id"] in self.hidden or job["id"] in self.failing or job["id"] not in self.near
        name = job["name"]
        tail = " 앞 화면 글자는 그리지 않습니다."
        ok = False
        if job["ble"] == "CE80":
            note = "인스타360 은 목록만 둡니다. 확인된 셔터 명령이 없어 보내지 않았습니다."
        elif job["ble"] == "FFF0" and job["kind"] == "tally":
            note = "액션 5 앞 화면 탈리는 블루투스 명령에 없습니다."
        elif away:
            self.held = ""
            time.sleep(self.args.fail_time)
            note = f"{name} 에 세 번 붙지 못했습니다. 명령을 보내지 않았습니다."
        else:
            self.held = job["id"]
            time.sleep(self.args.job_time)
            ok = True
            # 펌웨어가 스스로 보내는 LED 값은 켜기 4, 끄기 0 입니다.
            own_led = f"91={4 if job['start'] else 0}"
            if job["kind"] == "record":
                self.wrote(job, f"셔터 {int(job['start'])}")
                if job["led"] and job["ble"] != "FFF0":
                    self.wrote(job, own_led)
            elif job["kind"] == "tally":
                self.wrote(job, own_led)
            else:
                self.wrote(job, f"{job['setting']}={job['option']}")
            led_fails = job["id"] in self.led_failing and job["ble"] != "FFF0"
            if job["ble"] == "FFF0":
                note = f"{name} 액션 5가 상태 0으로 받았습니다." + tail
            elif led_fails and (job["kind"] == "tally" or (job["kind"] == "record" and job["led"])):
                time.sleep(self.args.fail_time)
                ok = job["kind"] == "record"
                note = (f"{name} 셔터는 상태 0입니다. LED 91은 상태 0이 아닙니다." if ok
                        else f"{name} 고프로 LED 91이 상태 0으로 답하지 않았습니다.") + tail
            elif led_fails and job["setting"] == 91:
                time.sleep(self.args.fail_time)
                ok = False
                note = f"{name} 고프로 설정 91 가 상태 0으로 답하지 않았습니다."
            elif job["kind"] == "record":
                note = f"{name} 고프로가 상태 0으로 받았습니다." + tail
            elif job["kind"] == "tally":
                note = f"{name} 고프로 LED를 {'켰습니다' if job['start'] else '껐습니다'}. 상태 0입니다." + tail
            else:
                note = f"{name} 고프로 설정 {job['setting']} 값 {job['option']} 을 상태 0으로 받았습니다."
        recording = False
        with self.lock:
            row = self.find(job["id"])
            if job["kind"] == "record" and row:
                if ok:
                    row["recording"] = job["start"]
                recording = row["recording"]
        self.send_all({"ack": ok, "reason": note, "id": job["id"], "recording": recording, "tally": {"note": note}})
        self.publish()

    def control(self, order):
        ids = lambda key: set(order.get(key, []))
        self.hidden = (self.hidden | ids("hide")) - ids("show")
        self.failing = (self.failing | ids("fail")) - ids("heal")
        self.led_failing = (self.led_failing | ids("ledFail")) - ids("ledHeal")
        if "mute" in order:
            self.mute = bool(order["mute"])
        if order.get("drop"):
            with self.lock:
                clients, self.clients = self.clients, []
            for client in clients:
                try:
                    client.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
        self.scan()

    def serve(self, client):
        try:
            head = b""
            while b"\r\n\r\n" not in head:
                part = client.recv(2048)
                if not part:
                    return
                head += part
            key = next(line.split(b":", 1)[1].strip() for line in head.split(b"\r\n")
                       if line.lower().startswith(b"sec-websocket-key"))
            accept = base64.b64encode(hashlib.sha1(key + b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest())
            client.sendall(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                           b"Sec-WebSocket-Accept: " + accept + b"\r\n\r\n")
            with self.lock:
                self.clients.append(client)
            self.publish()
            while True:
                code, data = read_frame(client)
                if code == 8:
                    return
                if code == 9 and not self.mute:
                    write_frame(client, 10, data)
                if code == 1 and not self.mute:
                    self.handle(data.decode())
        except (OSError, EOFError, StopIteration):
            pass
        finally:
            with self.lock:
                if client in self.clients:
                    self.clients.remove(client)
            client.close()


def read_exact(client, count):
    data = b""
    while len(data) < count:
        part = client.recv(count - len(data))
        if not part:
            raise EOFError
        data += part
    return data


def read_frame(client):
    first, second = read_exact(client, 2)
    size = second & 127
    if size == 126:
        size = struct.unpack(">H", read_exact(client, 2))[0]
    elif size == 127:
        size = struct.unpack(">Q", read_exact(client, 8))[0]
    mask = read_exact(client, 4) if second & 128 else b"\0\0\0\0"
    return first & 15, bytes(byte ^ mask[at % 4] for at, byte in enumerate(read_exact(client, size)))


def write_frame(client, code, data):
    size = len(data)
    head = bytes([128 | code, size]) if size < 126 else bytes([128 | code, 126]) + struct.pack(">H", size)
    try:
        client.sendall(head + data)
    except OSError:
        pass


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--port", type=int, default=0)
    parser.add_argument("--cameras", type=int, default=len(CAMERAS))
    parser.add_argument("--scan", type=float, default=2.0, help="스캔 간격(초). 실제 보드는 8초")
    parser.add_argument("--job-time", type=float, default=0.4)
    parser.add_argument("--fail-time", type=float, default=1.0, help="붙지 못할 때 걸리는 시간. 실제 보드는 30초 안팎")
    parser.add_argument("--hide", nargs="*", default=[])
    parser.add_argument("--fail", nargs="*", default=[])
    parser.add_argument("--led-fail", nargs="*", default=[])
    args = parser.parse_args()
    server = socket.create_server(("127.0.0.1", args.port))
    args.port = server.getsockname()[1]
    hub = Hub(args)
    print(json.dumps({"port": args.port}), flush=True)

    def accept():
        while True:
            client, _ = server.accept()
            threading.Thread(target=hub.serve, args=(client,), daemon=True).start()

    threading.Thread(target=accept, daemon=True).start()
    threading.Thread(target=hub.run_jobs, daemon=True).start()
    for line in sys.stdin:
        if line.strip():
            hub.control(json.loads(line))


if __name__ == "__main__":
    main()
