"""TTS tieng Viet tu nhien (Google Translate TTS keep-alive + PyAV decode -> PCM 16 kHz int16)."""
from __future__ import annotations

import io, re

import av
import numpy as np
import requests

SAMPLE_RATE = 16000
_TTS_URL = "https://translate.google.com/translate_tts"
_HEADERS = {"User-Agent": "Mozilla/5.0"}
_sess = requests.Session()


def _split_chunks(text: str, limit: int = 180) -> list[str]:
    text = " ".join(text.split())
    if len(text) <= limit:
        return [text] if text else []
    out: list[str] = []
    cur = ""
    for part in re.split(r"(?<=[.!?,;:])\s+|\s+", text):
        if not part:
            continue
        if len(cur) + len(part) + 1 <= limit:
            cur = f"{cur} {part}".strip()
        else:
            if cur:
                out.append(cur)
            cur = part[:limit]
    if cur:
        out.append(cur)
    return out


def _fetch_mp3(chunk: str) -> bytes:
    for attempt in (1, 2):  # Mang chap chon: thu lai 1 lan
        try:
            r = _sess.get(
                _TTS_URL,
                params={"ie": "UTF-8", "q": chunk, "tl": "vi", "client": "tw-ob"},
                headers=_HEADERS,
                timeout=4.0,
            )
            r.raise_for_status()
            return r.content
        except requests.RequestException:
            if attempt == 2:
                raise
    return b""


def keep_warm() -> None:
    """Giu ket noi toi Google mo giua hai cau."""
    try:
        _sess.get("https://translate.google.com/generate_204", headers=_HEADERS, timeout=4.0)
    except requests.RequestException:
        pass


def _decode_mp3_to_pcm16(mp3_bytes: bytes, sr: int = SAMPLE_RATE) -> np.ndarray:
    if not mp3_bytes:
        return np.zeros(0, dtype=np.int16)
    resampler = av.AudioResampler(format="s16", layout="mono", rate=sr)
    chunks: list[np.ndarray] = []
    with av.open(io.BytesIO(mp3_bytes), format="mp3") as container:
        for frame in container.decode(audio=0):
            for out in resampler.resample(frame):
                chunks.append(out.to_ndarray().reshape(-1))
        for out in resampler.resample(None):
            chunks.append(out.to_ndarray().reshape(-1))
    return np.concatenate(chunks) if chunks else np.zeros(0, dtype=np.int16)


def tts_vi_pcm(vi_text: str, sr: int = SAMPLE_RATE) -> bytes:
    """Doc cau tieng Viet -> PCM 16 kHz mono int16 LE (rong neu khong tao duoc giong)."""
    parts = _split_chunks(vi_text)
    if not parts:
        return bytes(sr // 5 * 2)
    try:
        waves = [_decode_mp3_to_pcm16(_fetch_mp3(p), sr) for p in parts]
        arr = np.concatenate(waves).astype(np.float64)
    except Exception as exc:
        print(f"[VI_TTS] Loi tao giong tieng Viet: {type(exc).__name__}")
        return b""
    if arr.size == 0:
        return bytes(sr // 5 * 2)
    peak = float(np.max(np.abs(arr)))
    if peak > 100.0:
        arr = arr * (0.75 * 32767.0 / peak)
    return np.clip(np.round(arr), -32768, 32767).astype("<i2").tobytes()
