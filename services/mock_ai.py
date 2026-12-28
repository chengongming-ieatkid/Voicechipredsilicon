"""Dich vu AI gia lap (MOCK_AI=1) cho VoiceBridge chay tron vong offline.

Khong luu bat ky API key nao trong ma nguon. Bien moi truong:
  MOCK_AI=1 (mac dinh): STT tra chuoi co dinh, dich bang tu dien nho, TTS sinh tieng bip.
"""
from __future__ import annotations

import base64, math, os, time
from typing import Dict

import numpy as np

from services import directions

SAMPLE_RATE = 16000

MOCK_PHRASES = [
    "xin chao",
    "cam on",
    "toi can giup do",
    "hen gap lai",
    "hom nay troi dep",
]

VI_TO_EN: Dict[str, str] = {
    "xin chao": "Hello",
    "cam on": "Thank you",
    "toi can giup do": "I need help",
    "hen gap lai": "See you later",
    "hom nay troi dep": "Nice weather",
    "chao buoi sang": "Good morning",
    "tam biet": "Goodbye",
}

_utterance_idx = 0


def mock_stt(pcm_bytes: bytes, sr: int = SAMPLE_RATE) -> str:
    """Tra ve chuoi tieng Viet co dinh (luan phien de de quan sat tren LCD)."""
    global _utterance_idx
    _ = (pcm_bytes, sr)
    phrase = MOCK_PHRASES[_utterance_idx % len(MOCK_PHRASES)]
    _utterance_idx += 1
    return phrase


def mock_translate(vi_text: str) -> str:
    """Dich Viet -> Anh bang tu dien nho offline."""
    key = vi_text.strip().lower()
    return VI_TO_EN.get(key, f"EN: {vi_text[:12]}")


def mock_tts(en_text: str, sr: int = SAMPLE_RATE) -> bytes:
    """Sinh tieng bip nhac 16 kHz mono int16 LE (so not theo so tu)."""
    words = max(1, min(4, len(en_text.split())))
    base_freqs = [523.25, 659.25, 783.99, 1046.50]  # Hop am C5-E5-G5-C6
    note_s = 0.16
    gap_s = 0.05
    chunks = []
    for i in range(words):
        freq = base_freqs[i % len(base_freqs)]
        n = int(note_s * sr)
        t = np.arange(n, dtype=np.float64) / sr
        env = np.ones(n, dtype=np.float64)
        fade = min(int(0.015 * sr), n // 4)
        if fade > 0:
            env[:fade] = np.linspace(0.0, 1.0, fade)
            env[-fade:] = np.linspace(1.0, 0.0, fade)
        wave = 0.45 * 32767.0 * env * np.sin(2.0 * math.pi * freq * t)
        chunks.append(wave.astype("<i2"))
        chunks.append(np.zeros(int(gap_s * sr), dtype="<i2"))
    pcm = np.concatenate(chunks)
    return pcm.tobytes()


def process_utterance(pcm_bytes: bytes, sr: int = SAMPLE_RATE,
                      direction: str = directions.VI2EN) -> dict:
    """Xu ly tron vong STT -> Dich -> TTS (offline khi MOCK_AI=1)."""
    mock_flag = os.getenv("MOCK_AI", "1")
    if mock_flag != "1":
        raise NotImplementedError(
            "Che do Cloud (MOCK_AI=0) chua cau hinh o Chang 1. "
            "Dat bien moi truong MOCK_AI=1 de chay offline."
        )

    t0 = time.perf_counter()
    vi_text = mock_stt(pcm_bytes, sr)
    t1 = time.perf_counter()
    en_text = mock_translate(vi_text)
    t2 = time.perf_counter()
    # Tu nhan biet: cau gia lap doi luot Viet, Anh, Viet...
    to_vi = direction == directions.EN2VI or (direction == directions.AUTO and _utterance_idx % 2 == 0)
    src_text, out_text = (en_text, vi_text) if to_vi else (vi_text, en_text)
    tts_pcm = mock_tts(out_text, sr)
    t3 = time.perf_counter()

    return {
        "mode": "mock",
        "vi_text": vi_text,
        "en_text": en_text,
        "lang": "Tiếng Anh" if to_vi else "Tiếng Việt",
        "src_text": src_text,
        "out_text": out_text,
        "out_lang": "vi" if to_vi else "en",
        "lcd_text": out_text,
        "tts_error": "",
        "sample_rate": sr,
        "pcm_bytes": len(tts_pcm),
        "pcm_b64": base64.b64encode(tts_pcm).decode("ascii"),
        "stt_ms": round((t1 - t0) * 1000.0, 2),
        "mt_ms": round((t2 - t1) * 1000.0, 2),
        "tts_ms": round((t3 - t2) * 1000.0, 2),
        "total_ms": round((t3 - t0) * 1000.0, 2),
    }
