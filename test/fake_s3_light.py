#!/usr/bin/env python3
"""S3 조명 보드(esp32-c3/src/main.cpp, ulanzi_ble.cpp)를 흉내 내는 가짜 보드.

이 컴퓨터 안(127.0.0.1)에서만 열리고, 블루투스나 실제 조명은 전혀 쓰지 않습니다.
한 번에 한 가지 일만 하고, 답을 보낸 쪽에만 순서대로 돌려주는 것까지 펌웨어와 같게 합니다.

    python3 test/fake_s3_light.py --port 8282
    python3 test/fake_s3_light.py --fw 1.0.89     붙어 있어도 조명에 쓴 뒤 답하는 예전 방식

표준 출력: 첫 줄은 {"port": N}, 그다음은 받은 명령 한 줄씩.
보드가 조명에 썼을 값은 {"wrote": "<id> 밝기 60% · 4500K"}, {"wrote": "<id> 끄기"} 처럼 쓴 순서대로 나옵니다.
표준 입력(한 줄에 JSON 하나)으로 상황을 바꿉니다.
    {"lose": ["id"]} {"back": ["id"]}   조명 전원 끄기·켜기
    {"drop": true}                      모든 연결 끊기
    {"mute": true}                      연결은 둔 채 아무 답도 하지 않기
"""
import argparse
import base64
import hashlib
import json
import queue
import socket
import sys
import threading
import time

from fake_olimex_hub import read_frame, write_frame

LIGHTS = [
    {"id": "a4:c1:38:cc:67:55", "name": "Ulanzi light(6755)"},
    {"id": "a4:c1:38:cc:dd:de", "name": "Ulanzi light(DDDE)"},
    {"id": "a4:c1:38:cc:12:34", "name": "Ulanzi light(1234)"},
]


class Board:
    def __init__(self, args):
        self.args = args
        self.inbox = queue.Queue()
        self.clients = []
        self.mute = False
        self.gone = set(args.lost)
        self.saved = [dict(row) for row in LIGHTS[: args.lights]]
        self.linked = {row["id"] for row in self.saved} - self.gone
        self.pending = {}
        self.found = []

    def say(self, message):
        print(json.dumps(message, ensure_ascii=False, sort_keys=True), flush=True)

    def slim(self, client, message):
        message.update(job=self.args.job, slot="s3" if self.args.job == "light" else "oled",
                       fw=self.args.fw, host="127.0.0.1", wifiRssi=-52)
        self.send(client, message)

    def send(self, client, message):
        if not self.mute:
            write_frame(client, 1, json.dumps(message, ensure_ascii=False).encode())

    def reply(self, client, ack, reason, **more):
        rows = []
        for index, row in enumerate(self.saved):
            linked = row["id"] in self.linked
            rows.append({"index": index, **row, "linked": linked, **({"rssi": -61 - index * 7} if linked else {})})
        self.slim(client, {"ack": ack, "reason": reason, "wifiMac": "02:00:00:00:01:53", "apMac": "02:00:00:00:01:54",
                           "savedLights": len(rows), "savedLightsList": rows, **more})

    def handle(self, client, text):
        doc = json.loads(text)
        op, action = doc.get("op", ""), doc.get("action", "")
        if op == "ping":
            return self.slim(client, {"pong": True})
        if op != "light":
            return self.reply(client, False, "이 기판이 받지 않는 명령입니다.")
        self.say(doc)
        if self.args.job != "light":
            return self.reply(client, False, "이 C3 는 조명이 아닙니다. 명령을 수행하지 않았습니다.")
        if action == "scan":
            self.scan()
            return self.reply(client, True, f"울란지 후보 {len(self.found)} 대를 블루투스에서 찾았습니다.", lights=self.found)
        if action == "pair":
            return self.reply(client, *self.pair(doc.get("id", ""), doc.get("name", "")))
        if action == "auto":
            self.scan()
            if not self.found:
                return self.reply(client, False, "울란지를 찾지 못했습니다.")
            self.saved = [dict(row) for row in self.found[:2]]
            results = [self.join(at) for at in range(len(self.saved))]
            return self.reply(client, results[0][0], " · ".join(text for _, text in results))
        value = (int(doc.get("brightness", 40)), int(doc.get("kelvin", 4500)), bool(doc.get("on", True)))
        at = next((at for at, row in enumerate(self.saved) if row["id"] == doc.get("id")), doc.get("index", -1))
        self.reply(client, *self.apply(at, value))

    def scan(self):
        time.sleep(self.args.scan_time)
        # 붙어 있는 조명은 광고를 멈추므로 찾기에 나오지 않습니다.
        self.found = [dict(row) for row in LIGHTS if row["id"] not in self.gone | self.linked]

    def pair(self, key, name):
        at = next((at for at, row in enumerate(self.saved) if key in (row["id"], "") or row["name"] == name), None)
        if at is None:
            at = len(self.saved) if len(self.saved) < 2 else 1
            row = {"id": key, "name": name}
            if at < len(self.saved):
                self.linked.discard(self.saved[at]["id"])
                self.saved[at] = row
            else:
                self.saved.append(row)
        return self.join(at)

    def join(self, at):
        row = self.saved[at]
        if row["id"] in self.gone:
            time.sleep(self.args.fail_time)
            return False, "울란지 블루투스에 붙지 못했습니다. 전원·다른 기기(폰/패드) 연결을 끊고 다시 누르세요."
        self.linked.add(row["id"])
        return True, f"울란지 {row['name']} 에 블루투스로 붙었습니다."

    def apply(self, at, value):
        if not 0 <= at < len(self.saved):
            return False, f"울란지 칸 {at} 가 비어 있습니다. 먼저 스캔·붙이기를 하세요."
        key = self.saved[at]["id"]
        if key in self.linked and self.args.fw != "1.0.89":
            time.sleep(self.args.queue_time)
            self.pending[key] = value
            return True, f"울란지 칸 {at} 최신값을 예약했습니다."
        if key not in self.linked:
            ok, reason = self.join(at)
            if not ok:
                return ok, reason
        time.sleep(self.args.set_time)
        return self.write(key, value)

    def write(self, key, value):
        brightness, kelvin, on = value
        name = next((row["name"] for row in self.saved if row["id"] == key), "")
        if key in self.gone:
            self.linked.discard(key)
            return False, "울란지 밝기를 쓰지 못했습니다."
        self.say({"wrote": f"{key} " + (f"밝기 {brightness}% · {kelvin}K" if on else "끄기")})
        return True, (f"울란지 {name} 켜기·밝기 {brightness}·색온도 {kelvin}K 를 보냈습니다." if on
                      else f"울란지 {name} 끄기를 보냈습니다.")

    def run(self):
        while True:
            try:
                kind, *rest = self.inbox.get(timeout=0.02)
            except queue.Empty:
                kind = ""
            if kind == "text" and not self.mute:
                self.handle(*rest)
            elif kind == "order":
                self.control(rest[0])
            for key in list(self.pending):
                if key in self.linked:
                    self.write(key, self.pending.pop(key))
            self.linked |= {row["id"] for row in self.saved} - self.gone

    def control(self, order):
        lost = set(order.get("lose", []))
        self.gone = (self.gone | lost) - set(order.get("back", []))
        self.linked -= lost
        self.mute = bool(order.get("mute", self.mute))
        if order.get("drop"):
            for client in self.clients:
                try:
                    client.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass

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
            self.clients.append(client)
            self.slim(client, {"hello": True, "reason": "연결만 되었습니다. 아직 명령을 수행하지 않았습니다."})
            while True:
                code, data = read_frame(client)
                if code == 8:
                    return
                if code == 1:
                    self.inbox.put(("text", client, data.decode()))
        except (OSError, EOFError, StopIteration):
            pass
        finally:
            if client in self.clients:
                self.clients.remove(client)
            client.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--port", type=int, default=0)
    parser.add_argument("--fw", default="1.0.93")
    parser.add_argument("--job", default="light", help="ronin 을 주면 조명 보드가 아닌 척합니다")
    parser.add_argument("--lights", type=int, default=2, help="보드에 저장된 조명 수")
    parser.add_argument("--lost", nargs="*", default=[], help="처음부터 꺼져 있는 조명 id")
    parser.add_argument("--queue-time", type=float, default=0.08, help="1.0.93 이 예약하고 답하는 시간")
    parser.add_argument("--set-time", type=float, default=0.3, help="1.0.89 가 조명에 쓰는 시간")
    parser.add_argument("--scan-time", type=float, default=1.0, help="실제 보드는 6초 안팎")
    parser.add_argument("--fail-time", type=float, default=1.0, help="붙지 못할 때 걸리는 시간. 실제 보드는 8초 안팎")
    args = parser.parse_args()
    server = socket.create_server(("127.0.0.1", args.port))
    board = Board(args)
    print(json.dumps({"port": server.getsockname()[1]}), flush=True)

    def accept():
        while True:
            client, _ = server.accept()
            client.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            threading.Thread(target=board.serve, args=(client,), daemon=True).start()

    threading.Thread(target=accept, daemon=True).start()
    threading.Thread(target=board.run, daemon=True).start()
    for line in sys.stdin:
        if line.strip():
            board.inbox.put(("order", json.loads(line)))


if __name__ == "__main__":
    main()
