#!/usr/bin/env python3
"""Kiem tra giong doc Anh va Viet tren may nay (khong can board, khong can mang).

Chay: python tools/check_voice.py
"""
import os, sys, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path[:0] = [ROOT, os.path.join(ROOT, "tools")]
from record_wav import write_wav_int16
from services.real_ai import speak

ok = True
for lang, text in (("en", "Hello, nice to meet you."), ("vi", "Xin chào, rất vui được gặp bạn.")):
    try:
        speak(text, lang)  # Lan dau tinh ca khoi dong
        t0 = time.perf_counter()
        pcm = speak(text, lang)
        ms = (time.perf_counter() - t0) * 1000
        out = os.path.join(ROOT, "build", f"voice_{lang}.wav")
        os.makedirs(os.path.dirname(out), exist_ok=True)
        write_wav_int16(out, pcm)
        print(f"[OK]  {lang}: {len(pcm) / 32000:.1f} s tieng, tao mat {ms:.0f} ms -> {out}")
    except Exception as exc:
        ok = False
        print(f"[LOI] {lang}: {exc}")
sys.exit(0 if ok else 1)
