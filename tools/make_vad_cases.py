#!/usr/bin/env python3
"""Tao bo cau thu chot cau cho tb/tb_vad_compare.v (macOS: dung `say -v Linh`).

Moi ca: 2 s nen + cau noi + 4 s nen, xuat hex 16-bit va moc dau/cuoi that cua cau noi.
Chay: python tools/make_vad_cases.py build/sim_vad
"""
import json, os, subprocess, sys, tempfile, warnings
from concurrent.futures import ThreadPoolExecutor

import numpy as np
from scipy.io import wavfile
from scipy.signal import fftconvolve, lfilter, resample_poly

warnings.filterwarnings("ignore", category=wavfile.WavFileWarning)
SR = 16000
# ten, loai, van ban ("|0.3|" = ngung 0,3 s), tuy chon
CASES = [
    ("chao", "Chào hỏi ngắn", "Chào", {}),
    ("xin_chao", "Chào hỏi", "Xin chào bạn", {}),
    ("cam_on", "Cảm ơn", "Cảm ơn bạn rất nhiều", {}),
    ("khong", "Một từ", "Không", {}),
    ("ten", "Câu hỏi", "Bạn tên là gì", {}),
    ("ve_sinh", "Hỏi đường", "Nhà vệ sinh ở đâu", {}),
    ("gia", "Số tiền", "Cái này giá năm mươi nghìn đồng", {}),
    ("rieng", "Tên riêng", "Tôi là Lan, tôi đến từ Đà Nẵng", {}),
    ("cap_cuu", "Khẩn cấp", "Làm ơn gọi xe cấp cứu giúp tôi", {}),
    ("dai", "Câu dài", "Cuộc họp dời từ ba giờ chiều sang chín giờ sáng thứ hai tuần sau, "
                        "nhờ bạn báo lại cho mọi người", {}),
    ("nhanh", "Nói nhanh", "Hôm nay trời đẹp chúng ta đi uống cà phê nhé", {"rate": 260}),
    ("cham", "Nói chậm", "Hôm nay trời đẹp chúng ta đi uống cà phê nhé", {"rate": 110}),
    ("tram", "Giọng trầm", "Tôi bị đau đầu từ sáng hôm qua", {"pitch": 0.8}),
    ("nho", "Nói nhỏ", "Tôi bị đau đầu từ sáng hôm qua", {"peak": 1200}),
    ("to", "Nói to", "Tôi bị đau đầu từ sáng hôm qua", {"peak": 15000}),
    ("ngung_03", "Ngập ngừng 0,3 s", "Hôm nay trời đẹp|0.3|chúng ta đi uống cà phê", {}),
    ("ngung_045", "Ngập ngừng 0,45 s", "Hôm nay trời đẹp|0.45|chúng ta đi uống cà phê", {}),
    ("ngung_06", "Ngập ngừng 0,6 s", "Hôm nay trời đẹp|0.6|chúng ta đi uống cà phê", {}),
    ("ngung_075", "Ngập ngừng 0,75 s", "Hôm nay trời đẹp|0.75|chúng ta đi uống cà phê", {}),
    ("chao_dong", "Chào + tiếng động vặt", "Chào", {"clicks": 1}),
    ("dau_dong", "Câu vừa + tiếng động vặt", "Tôi bị đau đầu từ sáng hôm qua", {"clicks": 1}),
    ("chao_tho", "Chào + hơi thở", "Chào", {"breath": 1}),
    ("chao_vang", "Chào, phòng vang", "Chào", {"rt": 0.7}),
    ("chao_quat", "Chào + quạt", "Chào", {"fan": 200}),
    ("dau_quat", "Câu vừa + quạt", "Tôi bị đau đầu từ sáng hôm qua", {"fan": 200}),
    ("chao_u", "Chào + ù điện 50 Hz", "Chào", {"hum": 400}),
    ("dau_dong_nguoi", "Câu vừa + đám đông", "Tôi bị đau đầu từ sáng hôm qua", {"crowd": 250}),
]


def say(text, rate=None):
    with tempfile.TemporaryDirectory() as td:
        p = os.path.join(td, "v.wav")
        subprocess.run(["say", "-v", "Linh"] + (["-r", str(rate)] if rate else []) +
                       ["-o", p, "--file-format=WAVE", f"--data-format=LEI16@{SR}", text], check=True)
        x = wavfile.read(p)[1].astype(float)
    if x.size == 0 or np.max(np.abs(x)) < 100:
        raise RuntimeError(f"Giong Linh khong ra tieng: {text}")
    k = np.flatnonzero(np.abs(x) > 0.02 * np.max(np.abs(x)))
    return x[k[0]:k[-1] + 1]


def level(x, mean_abs):
    return x * (mean_abs / np.mean(np.abs(x)))


def make(idx, name, text, o, crowd):
    rng = np.random.default_rng(100 + idx)
    parts = []
    for i, t in enumerate(text.split("|")):
        parts.append(np.zeros(int(float(t) * SR)) if i % 2 else say(t, o.get("rate")))
    s = np.concatenate(parts)
    if "pitch" in o:
        s = resample_poly(s, 100, int(100 * o["pitch"]))
    s *= o.get("peak", 5000) / np.max(np.abs(s))
    a, b = 2 * SR, 2 * SR + s.size
    n = b + 4 * SR
    dry = np.zeros(n); dry[a:b] = s
    rt = o.get("rt", 0.3)  # Tieng vang phong
    m = int(rt * SR)
    ir = rng.normal(0, 1, m) * 10 ** (-3 * np.arange(m) / m)
    ir *= 0.25 / np.sqrt(np.sum(ir ** 2)); ir[0] = 1.0
    x = fftconvolve(dry, ir)[:n]
    t = np.arange(n) / SR
    # Nen phong yen: on mau, lon nho cham, |x| trung binh ~40 truoc gain
    x += level(lfilter([1], [1, -0.85], rng.normal(0, 1, n)) * (1 + 0.15 * np.sin(2 * np.pi * 0.4 * t + idx)), 40)
    if "fan" in o:
        x += level(lfilter([1], [1, -0.95], rng.normal(0, 1, n)), o["fan"])
    if "hum" in o:
        x += o["hum"] * (np.sin(2 * np.pi * 50 * t) + 0.3 * np.sin(2 * np.pi * 150 * t))
    if "crowd" in o:
        x += level(sum(np.roll(np.resize(crowd, n), int(rng.integers(n))) for _ in range(6)), o["crowd"])
    if "clicks" in o:  # Go ban, ghe, chuot: 10-25 ms, cach nhau 0,25-0,45 s sau cau noi
        p = b + int(0.2 * SR)
        while p < n - SR // 10:
            w = int(rng.uniform(0.010, 0.025) * SR)
            x[p:p + w] += rng.normal(0, 700, w) * np.hanning(w)
            p += int(rng.uniform(0.25, 0.45) * SR)
    if "breath" in o:  # 0,3 s hoi tho, bat dau sau cau noi 0,25 s
        p, w = b + int(0.25 * SR), int(0.3 * SR)
        x[p:p + w] += rng.normal(0, 220, w) * np.hanning(w)
    pcm = np.clip(np.round(x), -32768, 32767).astype("<i2")
    return pcm, a / SR * 1000, b / SR * 1000


def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    crowd = say("Hôm qua tôi đi chợ mua rau, gặp chị Lan đang nói chuyện với mấy người bán cá, vui lắm")
    def job(it):
        idx, (name, kind, text, o) = it
        pcm, a, b = make(idx, name, text, o, crowd)
        with open(os.path.join(out, name + ".hex"), "w") as fh:
            fh.write("\n".join(f"{int(v) & 0xFFFF:04x}" for v in pcm) + "\n")
        wavfile.write(os.path.join(out, name + ".wav"), SR, pcm)
        return {"name": name, "kind": kind, "text": text, "start": a, "end": b}
    with ThreadPoolExecutor(4) as ex:
        meta = list(ex.map(job, enumerate(CASES)))
    with open(os.path.join(out, "cases.json"), "w", encoding="utf-8") as fh:
        json.dump(meta, fh, ensure_ascii=False, indent=1)
    print(f"{len(meta)} ca, tong {sum(m['end'] / 1000 + 4 for m in meta):.0f} s")


if __name__ == "__main__":
    main()
