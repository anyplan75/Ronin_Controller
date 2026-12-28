// 짐벌 알림에서 각도를 잘리지 않게, 한 번씩만 꺼내는지 봅니다. 장비에는 연결하지 않습니다.
// 자료: test/fixtures/ronin_notify.txt (DJI 앱으로 조종할 때의 블루투스 캡처)
#include <cstdio>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

#include "../esp32-c3/include/duml_stream.h"

using Bytes = std::vector<uint8_t>;
static int fails = 0;

static void expect(bool ok, const std::string& what) {
  if (ok) return;
  std::printf("실패: %s\n", what.c_str());
  fails++;
}

struct Note { uint32_t ms; Bytes data; };
struct Clip { std::string name; std::vector<Note> notes; std::vector<DumlAngles> angles; };

static bool same(const DumlAngles& a, const DumlAngles& b) {
  return a.pitch == b.pitch && a.roll == b.roll && a.yaw == b.yaw;
}

static std::vector<Clip> load(const char* path) {
  std::vector<Clip> clips;
  std::ifstream in(path);
  std::string line;
  while (std::getline(in, line)) {
    std::istringstream s(line);
    std::string kind;
    s >> kind;
    if (kind == "clip") {
      clips.push_back({});
      s >> clips.back().name;
    } else if (kind == "n") {
      Note n;
      std::string hex;
      s >> n.ms >> hex;
      for (size_t i = 0; i + 1 < hex.size(); i += 2) n.data.push_back((uint8_t)std::stoi(hex.substr(i, 2), nullptr, 16));
      clips.back().notes.push_back(n);
    } else if (kind == "a") {
      uint32_t ms;
      int yaw, pitch, roll;
      s >> ms >> yaw >> pitch >> roll;
      DumlAngles a;
      a.yaw = (int16_t)yaw; a.pitch = (int16_t)pitch; a.roll = (int16_t)roll;
      clips.back().angles.push_back(a);
    }
  }
  return clips;
}

struct Reader {
  DumlStream stream;
  GimbalAngleReport report;
  std::vector<DumlAngles> got;
  void feed(const Bytes& d, uint32_t ms) {
    stream.feed(d.data(), d.size(), [&](uint8_t set, uint8_t id, const uint8_t* p, size_t n) {
      DumlAngles a;
      if (set != 0x04 || id != 0x66 || !dumlReadAngles(p, n, &a)) return;
      report.received(a, ms);
      got.push_back(a);
    });
  }
};

/// 예전 방식: 256바이트 칸이 차면 그 알림의 뒤를 버리고, 다음 알림에서 칸을 비웁니다.
static size_t oldWay(const Clip& clip) {
  uint8_t buf[256];
  size_t len = 0;
  std::vector<DumlAngles> seen;
  size_t frames = 0;
  for (const Note& n : clip.notes) {
    if (len >= sizeof(buf)) len = 0;
    const size_t before = len;
    size_t take = n.data.size();
    if (len + take > sizeof(buf)) take = sizeof(buf) - len;
    memcpy(buf + len, n.data.data(), take);
    len += take;
    for (size_t i = 0; i + 13 <= len; i++) {
      if (buf[i] != 0x55) continue;
      const size_t total = (size_t)buf[i + 1] | (((size_t)(buf[i + 2] & 3)) << 8);
      if (total < 13 || total > 200 || i + total > len || i + total <= before) continue;
      if (dumlCrc16(buf + i, total - 2) != (uint16_t)(buf[i + total - 2] | (buf[i + total - 1] << 8))) continue;
      DumlAngles a;
      if (buf[i + 9] == 0x04 && buf[i + 10] == 0x66 && dumlReadAngles(buf + i + 11, total - 13, &a)) frames++;
    }
  }
  return frames;
}

static Bytes angleFrame(int yaw, int pitch, int roll) {
  Bytes p(1 + 12, 0);
  const int tags[3][2] = {{0x22, pitch}, {0x23, roll}, {0x24, yaw}};
  for (int i = 0; i < 3; i++) {
    p[1 + i * 4] = (uint8_t)tags[i][0];
    p[2 + i * 4] = 2;
    p[3 + i * 4] = (uint8_t)(tags[i][1] & 0xFF);
    p[4 + i * 4] = (uint8_t)((tags[i][1] >> 8) & 0xFF);
  }
  Bytes f(64);
  f.resize(dumlBuildSR(f.data(), f.size(), 0x04, 0x02, 1, 0, 0x04, 0x66, p.data(), p.size()));
  return f;
}

static Bytes joined(std::initializer_list<Bytes> parts) {
  Bytes out;
  for (const Bytes& p : parts) out.insert(out.end(), p.begin(), p.end());
  return out;
}

int main() {
  const std::vector<Clip> clips = load("test/fixtures/ronin_notify.txt");
  expect(clips.size() == 8, "캡처 구간 8개");
  size_t total = 0, oldTotal = 0;
  for (const Clip& clip : clips) {
    Reader r;
    for (const Note& n : clip.notes) r.feed(n.data, n.ms);
    bool equal = r.got.size() == clip.angles.size();
    for (size_t i = 0; equal && i < r.got.size(); i++) equal = same(r.got[i], clip.angles[i]);
    expect(equal, clip.name + ": 새 각도를 빠짐없이 한 번씩 받는다");
    expect(r.report.seq == clip.angles.size(), clip.name + ": 횟수가 실제 새 각도 수와 같다");
    total += clip.angles.size();
    oldTotal += oldWay(clip);

    // 알림 하나를 통째로 잃어도 틀린 각도를 만들지 않고, 그 알림에 걸친 것만 잃습니다.
    for (size_t lost = 0; lost < clip.notes.size(); lost++) {
      Reader hole;
      for (size_t i = 0; i < clip.notes.size(); i++) if (i != lost) hole.feed(clip.notes[i].data, clip.notes[i].ms);
      size_t at = 0;
      bool real = true;
      for (const DumlAngles& a : hole.got) {
        while (at < clip.angles.size() && !same(a, clip.angles[at])) at++;
        if (at++ >= clip.angles.size()) real = false;
      }
      if (!real || hole.got.size() + 2 < clip.angles.size()) {
        expect(false, clip.name + ": 알림을 잃었을 때 틀린 각도나 많은 손실이 생겼다");
        break;
      }
    }
  }
  expect(oldTotal < total, "예전 256바이트 방식은 같은 캡처에서 각도를 잃는다(고치기 전 실패 재현)");
  std::printf("캡처 새 각도 %zu개: 새 방식 %zu개, 예전 256바이트 방식 %zu개\n", total, total, oldTotal);

  const Bytes f = angleFrame(1797, -52, 3);
  for (size_t cut = 1; cut < f.size(); cut++) {
    Reader r;
    r.feed(Bytes(f.begin(), f.begin() + cut), 1);
    expect(r.got.empty(), "덜 온 각도는 쓰지 않는다");
    r.feed(Bytes(f.begin() + cut, f.end()), 2);
    expect(r.got.size() == 1 && r.got[0].yaw == 1797 && r.got[0].pitch == -52, "어디서 나뉘어도 이어 붙인다");

    Reader broken;
    broken.feed(joined({Bytes(f.begin(), f.begin() + cut), angleFrame(200, 100, 0)}), 1);
    broken.feed(Bytes(64, 0), 2);
    expect(broken.got.size() == 1 && broken.got[0].yaw == 200, "잘린 각도는 버리고 뒤의 온전한 각도는 살린다");
  }
  for (size_t i = 0; i < f.size(); i++) {
    Bytes bad = f;
    bad[i] ^= 0x10;
    Reader r;
    r.feed(joined({bad, Bytes(320, 0)}), 1);
    expect(r.got.empty(), "값이 하나라도 깨진 각도는 쓰지 않는다");
  }

  Reader wrap;
  wrap.feed(joined({Bytes(200, 0xAA), angleFrame(1799, 0, 0), angleFrame(-1799, 0, 0)}), 5);
  expect(wrap.got.size() == 2 && wrap.got[0].yaw == 1799 && wrap.got[1].yaw == -1799, "180도를 넘어도 부호까지 그대로 읽는다");

  Bytes idle = angleFrame(10, 20, 30);
  Reader rest;
  rest.feed(angleFrame(10, 20, 30), 1000);
  Bytes empty(8, 0), noAngles(64);
  noAngles.resize(dumlBuildSR(noAngles.data(), noAngles.size(), 0x04, 0x02, 1, 0, 0x04, 0x66, empty.data(), empty.size()));
  rest.feed(noAngles, 2000);
  expect(rest.report.seq == 1 && rest.report.ageMs(2500) == 1500, "각도가 빠진 답은 새 각도로 세지 않고 나이만 늘어난다");
  rest.report.linkLost();
  expect(!rest.report.live && rest.report.ageMs(3000) == -1, "끊기면 옛 각도를 유효하다고 하지 않는다");
  rest.stream.reset();
  rest.feed(idle, 4000);
  expect(rest.report.live && rest.report.seq == 2, "다시 붙어 새 각도가 오면 이어서 센다");

  if (fails) return 1;
  std::printf("짐벌 각도 받기 통과\n");
  return 0;
}
