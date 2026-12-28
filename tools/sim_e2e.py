#!/usr/bin/env python3
"""Chay tron luong voi board gia (thoi diem START/END lay tu tb_vad_compare) va Gemini gia.

uart_bridge.py va server.py la code that. Chay: python tools/sim_e2e.py build/sim_vad [giay_gemini]
"""
import base64, contextlib, io, json, os, struct, sys, threading, time
from concurrent.futures import ThreadPoolExecutor

import numpy as np
import uvicorn
from scipy.io import wavfile
from scipy.signal import lfilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path[:0] = [ROOT, os.path.join(ROOT, "tools")]
os.environ["MOCK_AI"] = "0"
import server, uart_bridge
from selftest_uart import FrameParser, pack_frame

D, GEMINI_S = sys.argv[1], float(sys.argv[2]) if len(sys.argv) > 2 else 1.2
PORT, fail_once = 8765, set()


def fake_ai(pcm, sr=16000, direction="vi2en"):
    time.sleep(GEMINI_S)
    x = np.frombuffer(pcm, dtype="<i2")
    if x[0] == 12345 and not fail_once:  # Ca thu loi mang: lan dau hong
        fail_once.add(1)
        raise RuntimeError("loi mang gia lap")
    tts = (3000 * np.sin(np.arange(8000) * 0.2)).astype("<i2").tobytes()
    return {"lang": "Tiếng Việt", "src_text": "x", "out_text": f"dur {len(pcm) // 32}",
            "out_lang": "en", "lcd_text": f"dur {len(pcm) // 32}", "tts_error": "",
            "pcm_b64": base64.b64encode(tts).decode(), "stt_ms": GEMINI_S * 1000, "mt_ms": 0, "tts_ms": 0, "total_ms": 0}


class Done(Exception):
    pass


class FakeBoard:
    """Doi vai FPGA: phat khung theo thoi gian that, nhan tieng va bao PLAY_START/DONE."""

    def __init__(self, name, k):
        ev = [ln.split() for ln in open(os.path.join(D, "out", name, "o.txt")) if ln.startswith(f"{k} ")]
        self.ok = len(ev) > 1 and ev[0][1] == "S" and ev[1][1] == "E"
        if not self.ok:
            return
        s, e = int(ev[0][2]) // 10, int(ev[1][2]) // 10
        x = wavfile.read(os.path.join(D, name + ".wav"))[1].astype(float)
        for _ in range(2):  # Loc 80 Hz x2 + gain x2 nhu duong mic V2
            x = lfilter([1, -1], [1, -(1 - 1 / 32)], x)
        pcm = np.clip(x * 2, -32768, 32767).astype("<i2").tobytes()
        self.first, self.t0, self.out, self.rx = max(0, s - 30), time.monotonic() - s / 100 + 0.1, bytearray(), FrameParser()
        self.t_max = e / 100 + 4 * GEMINI_S + 3
        q = [(s / 100, pack_frame(6, 0, b"\x01"))]
        for i in range(self.first, e):
            fl = 1 | (2 if i == self.first else 0) | (4 if i == e - 1 else 0)
            q.append((max(s, i + 1) / 100, pack_frame(1, (i - self.first) & 255, bytes([fl]) + pcm[i * 320:i * 320 + 320])))
        q.append((e / 100 - 0.0005, pack_frame(6, 0, b"\x02")))
        self.q = sorted(q, key=lambda z: z[0])
        self.t_play, self.got, self.text, self.next_st, self.t_done = None, 0, b"", 0.0, None

    def _pump(self):
        t = time.monotonic() - self.t0
        while self.q and self.q[0][0] <= t:
            self.out += self.q.pop(0)[1]
        if t >= self.next_st:
            self.next_st = t + 0.02
            self.out += pack_frame(5, 0, struct.pack(">BBHHBBB", 0, 0, 32768, 5, 0, 0, 0))
        if self.t_done and t > self.t_done:
            raise Done
        if t > self.t_max:
            raise Done

    @property
    def in_waiting(self):
        self._pump()
        return len(self.out)

    def read(self, n):
        r = bytes(self.out[:n]); del self.out[:n]
        return r

    def flush(self):
        pass

    def write(self, b):
        for ft, _, p in self.rx.feed(b):
            if ft == 2:
                self.got += len(p)
                if self.t_play is None and self.got >= 3200:
                    self.t_play = time.monotonic() - self.t0
                    self.out += pack_frame(6, 0, b"\x04")
                    self.t_done = self.t_play + 0.3


def run(c, k, early):
    b = FakeBoard(c["name"], k)
    if not b.ok:
        return None
    h = uart_bridge.VoiceBridgeHost(b, f"http://127.0.0.1:{PORT}", early=early)
    seen = {}
    orig = h.start_lcd_scroll
    h.start_lcd_scroll = lambda t: (seen.update(en=t), orig(t))
    fin = h.ai.finish
    def finish(pcm):
        r = fin(pcm); seen.update(early=r[1], calls=h.ai.calls); return r
    h.ai.finish = finish
    send = h.tel.send
    h.tel.send = lambda d: (seen.update(led=d["e2e_ms"]) if "e2e_ms" in d else None, send(d))
    try:
        h.run_forever()
    except Done:
        pass
    if b.t_play is None or "en" not in seen:
        return None
    heard_to = b.first * 10 + int(seen["en"].split()[1])
    return {"lat": b.t_play - c["end"] / 1000, "full": heard_to >= c["end"] - 20, **seen}


def main():
    server.process_utterance_real = fake_ai
    os.environ["GEMINI_API_KEY"] = "gia"
    threading.Thread(target=lambda: uvicorn.run(server.app, host="127.0.0.1", port=PORT, log_level="critical"), daemon=True).start()
    time.sleep(1.0)
    cases = json.load(open(os.path.join(D, "cases.json"), encoding="utf-8"))
    jobs = [(c, k, e) for c in cases for k, e in ((1, False), (2, True))]
    log = io.StringIO()
    with contextlib.redirect_stdout(log), ThreadPoolExecutor(6) as ex:
        res = list(ex.map(lambda j: run(*j), jobs))
    f = lambda r: "hỏng" if r is None else f"{r['lat']:.2f} s" + ("" if r["full"] else " (THIẾU CÂU)")
    print("| Loại | V2 cũ + PC cũ | V3 + gửi sớm | Gửi sớm dùng được | Lần gọi | Số LED |\n|---|---|---|---|---|---|")
    a, b = res[::2], res[1::2]
    for c, x, y in zip(cases, a, b):
        print(f"| {c['kind']} | {f(x)} | {f(y)} | " + ("-|-|-|" if y is None else
              f"{'có' if y['early'] else 'không'} | {y['calls']} | {y['led'] / 1000:.2f} s |"))
    both = [(x["lat"], y["lat"]) for x, y in zip(a, b) if x and y and x["full"] and y["full"]]
    print(f"{len(both)} ca chung: cu {np.median([p[0] for p in both]):.2f} s -> moi {np.median([p[1] for p in both]):.2f} s (giua)")
    ai = uart_bridge.EarlyTranslator(f"http://127.0.0.1:{PORT}")
    out = ai.finish(np.full(8000, 12345, "<i2").tobytes())[0].result()["out_text"]
    print("loi mang lan dau, thu lai:", "duoc" if fail_once and out == "dur 500" else "HONG")
    print("dashboard:", len(server.store.snapshot("")["history"]), "| loi trong log:", log.getvalue().count("[ERROR]"))


if __name__ == "__main__":
    main()
