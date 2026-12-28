#!/usr/bin/env python3
"""Thu dich 2 chieu khong can board va Gemini: board gia -> uart_bridge -> server -> giong doc that.

Gemini duoc thay bang ban gia tra loi theo dung cau lenh no nhan. Chay: python tools/test_two_way.py
"""
import contextlib, io, json, os, struct, sys, threading, time

import numpy as np
import requests, uvicorn

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path[:0] = [ROOT, os.path.join(ROOT, "tools")]
os.environ["MOCK_AI"], os.environ["GEMINI_API_KEY"] = "0", "gia"
os.environ["GEMINI_API_MODE"] = "generate_content"
import server, uart_bridge
from selftest_uart import FrameParser, pack_frame
from services import directions, real_ai

PORT, URL = 8766, "http://127.0.0.1:8766"
VI = {"src": "vi", "vi": "Nhà vệ sinh ở đâu?", "en": "Where is the restroom?", "lang": "Tiếng Việt (Nam)"}
EN = {"src": "en", "vi": "Tôi muốn mua một cái bánh mì.", "en": "I want to buy a banh mi.", "lang": "Tiếng Anh"}
spoken = {}  # Nguoi noi trong ca dang thu dung tieng gi


class FakeReply:
    def __init__(self, obj):
        self.obj = obj

    def raise_for_status(self):
        pass

    def json(self):
        return {"candidates": [{"content": {"parts": [{"text": json.dumps(self.obj, ensure_ascii=False)}]}}]}


def fake_gemini(url, headers=None, json=None, timeout=None):
    spoken["prompt"] = json["contents"][0]["parts"][1]["text"]
    time.sleep(0.3)
    return FakeReply(spoken["reply"])


class Board:
    """Noi 1 s roi im 0,8 s; bao switch qua STATUS; nhan tieng va chu LCD."""

    def __init__(self, sw, flip=None):
        self.t0, self.out, self.rx, self.sw = time.monotonic(), bytearray(), FrameParser(), sw
        rng = np.random.default_rng(1)
        x = np.concatenate([rng.normal(0, 20, 4800), rng.normal(0, 3000, 16000), rng.normal(0, 20, 12800)])
        pcm, n = x.astype("<i2").tobytes(), 210
        self.q = [(0.35, pack_frame(6, 0, b"\x01"))]
        for i in range(n):
            fl = 1 | (2 if i == 0 else 0) | (4 if i == n - 1 else 0)
            self.q.append((0.4 + i / 100, pack_frame(1, i & 255, bytes([fl]) + pcm[i * 320:i * 320 + 320])))
        self.q.append((0.4 + n / 100, pack_frame(6, 0, b"\x02")))
        self.flip, self.audio, self.lcd, self.next_st, self.state = flip, bytearray(), [], 0.0, 0

    @property
    def in_waiting(self):
        t = time.monotonic() - self.t0
        while self.q and self.q[0][0] <= t:
            self.out += self.q.pop(0)[1]
        if t >= self.next_st:
            self.next_st = t + 0.02
            sw = self.flip if self.flip is not None and t > 1.0 else self.sw
            self.out += pack_frame(5, 0, struct.pack(">BBHHBBB", self.state, 0, 32768, sw, 0, 0, 0))
        if t > 5.5:
            raise KeyboardInterrupt
        return len(self.out)

    def read(self, n):
        r = bytes(self.out[:n])
        del self.out[:n]
        return r

    def flush(self):
        pass

    def write(self, b):
        for ft, _, p in self.rx.feed(b):
            if ft == 2:
                if not self.audio:
                    self.out += pack_frame(6, 0, b"\x04")
                self.audio += p
            elif ft == 3:
                self.lcd.append(p.decode("ascii"))


def run(name, sw, reply, want_out, want_prompt, flip=None, no_voice=False):
    spoken["reply"] = reply
    worker, board, log = real_ai._tts_worker, Board(sw, flip), io.StringIO()
    if no_voice:
        class Missing:
            def synth_wav(self, *_):
                raise RuntimeError("May chua cai giong tieng Viet")
        real_ai._tts_worker = Missing()
    requests.post(URL + "/api/clear")
    try:
        with contextlib.redirect_stdout(log), contextlib.suppress(KeyboardInterrupt):
            uart_bridge.VoiceBridgeHost(board, URL).run_forever()
    finally:
        real_ai._tts_worker = worker
    hist = requests.get(URL + "/api/state").json()["history"]
    first = uart_bridge.wrap_lcd_lines(real_ai.strip_vn_accents(want_out))[0] if want_out else ""
    checks = {
        "dich": (hist[0]["out_text"] == want_out if want_out else not hist),
        "LCD": (any(s.startswith(first) for s in board.lcd) if want_out else True),
        "loa": (len(board.audio) > 16000) == (bool(want_out) and not no_voice),
        "lenh": spoken["prompt"] == want_prompt,
        "khong loi": "[ERROR]" not in log.getvalue(),
    }
    bad = [k for k, v in checks.items() if not v]
    print(f"{'PASS' if not bad else 'FAIL ' + ','.join(bad):<6} {name:<40} loa {len(board.audio) / 32000:.1f} s | "
          f"{hist[0]['src_text'] + ' -> ' + hist[0]['out_text'] if hist else '(im lang)'}")
    if bad:
        print(log.getvalue(), board.lcd)
    return not bad


def main():
    real_ai._http.post = fake_gemini
    threading.Thread(target=lambda: uvicorn.run(server.app, host="127.0.0.1", port=PORT, log_level="critical"),
                     daemon=True).start()
    time.sleep(1.0)
    en, vi, en2vi, auto = VI["en"], EN["vi"], directions.PROMPT_EN2VI, directions.PROMPT_AUTO
    none = {"src": "", "vi": "", "en": "", "lang": ""}
    ok = [
        run("SW5=0 SW6=0, noi Viet", 0x05, VI, en, real_ai._PROMPT),
        run("SW6=1, noi Anh", 0x45, EN, vi, en2vi),
        run("SW5=1, noi Viet", 0x25, VI, en, auto),
        run("SW5=1, noi Anh", 0x25, EN, vi, auto),
        run("SW5=1, chi co tieng on", 0x25, none, "", auto),
        run("Gat SW6 giua cau: cau do giu chieu cu", 0x05, VI, en, real_ai._PROMPT, flip=0x45),
        run("SW6=1, may thieu giong Viet", 0x45, EN, vi, en2vi, no_voice=True),
    ]
    print(f"{sum(ok)}/{len(ok)} ca dat")
    return 0 if all(ok) else 1


if __name__ == "__main__":
    sys.exit(main())
