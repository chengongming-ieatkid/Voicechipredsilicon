"""Dich vu AI that (Viet <-> Anh + TTS doc ban dich) da toi uu do tre thap.

Toi uu:
  1) Goi truc tiep REST bang requests.Session (HTTP keep-alive):
     - Mac dinh: generateContent voi gemini-2.5-flash (thinkingBudget=0, ~1.0 s).
     - Ho tro Interactions API (/v1beta/interactions) voi GEMINI_API_MODE=interactions
       (tu dong fallback sang gemini-2.5-flash neu model 503 qua tai).
  2) Giu 1 tien trinh giong doc Windows chay nong san (services/win_tts.py).
KHONG dat API key trong ma nguon; doc tu bien moi truong hoac file .env cuc bo.
"""
from __future__ import annotations

import base64, io, json, os, re, sys, tempfile, time, unicodedata, wave
from typing import Tuple

import numpy as np
import requests
from scipy.signal import resample_poly

from services import directions
from services.mac_tts import MacSayTTS
from services.win_tts import WarmWindowsTTS

SAMPLE_RATE = 16000
API_BASE = "https://generativelanguage.googleapis.com/v1beta"
_PROMPT = (
    "You are an expert speech translator specializing in ALL Vietnamese regional dialects "
    "(Northern / Bac, Central / Trung such as Nghe An, Ha Tinh, Hue, Quang Nam, Binh Dinh, "
    "and Southern / Nam such as Saigon and Mekong Delta, including local dialect words like "
    "mo, te, rang, rua, mi, tau, hong, ben, dzay) as well as ethnic minority languages spoken "
    "in Vietnam (e.g., Hmong / H'Mong, Khmer, Thai, Tay, Nung, Ede, Cham, Muong). "
    "Listen carefully to the audio, transcribe the exact speech into \"vi\" (use proper "
    "Vietnamese diacritics for Vietnamese; for an ethnic language write the original/phonetic "
    "text plus its Vietnamese meaning in parentheses if known), and translate it faithfully into "
    "natural English into \"en\". Set \"lang\" to a short Vietnamese label such as "
    "\"Tiếng Việt (Bắc)\", \"Tiếng Việt (Trung)\", \"Tiếng Việt (Nam)\", \"Tiếng Việt\", "
    "\"Tiếng H'Mông\", \"Tiếng Khmer\", \"Tiếng Thái\", etc. "
    "Do NOT invent or guess words if the audio is only silence, noise, clicks, or unintelligible; "
    "in that case return {\"vi\": \"\", \"en\": \"\", \"lang\": \"\"}. "
    "Return ONLY valid JSON: {\"vi\": \"...\", \"en\": \"...\", \"lang\": \"...\"}."
)

_PROMPTS = {directions.VI2EN: _PROMPT, directions.EN2VI: directions.PROMPT_EN2VI,
            directions.AUTO: directions.PROMPT_AUTO}
_tts_worker = MacSayTTS() if sys.platform == "darwin" else WarmWindowsTTS()
_http = requests.Session()


def strip_vn_accents(text: str) -> str:
    """Bo dau tieng Viet thanh ASCII sach."""
    s = text.replace("đ", "d").replace("Đ", "D")
    nfkd = unicodedata.normalize("NFKD", s)
    return "".join(ch for ch in nfkd if not unicodedata.combining(ch)).encode("ascii", "ignore").decode("ascii").strip()


def normalize_mic_pcm(pcm_bytes: bytes) -> Tuple[bytes, bool]:
    """Khu DC du, loc im lang va auto-gain co gioi han cho audio INMP441."""
    if len(pcm_bytes) < 2:
        return pcm_bytes, False
    n = len(pcm_bytes) - (len(pcm_bytes) % 2)
    arr = np.frombuffer(pcm_bytes[:n], dtype="<i2").astype(np.float64)
    arr = arr - np.mean(arr)
    peak = float(np.max(np.abs(arr)))
    if peak < 30.0:
        return b"", False
    gain = min(16.0, (0.8 * 32767.0) / peak)
    arr = np.clip(np.round(arr * gain), -32768, 32767).astype("<i2")
    return arr.tobytes(), True


def pcm16_to_wav_bytes(pcm_bytes: bytes, sr: int = SAMPLE_RATE) -> bytes:
    """Dong goi PCM 16-bit mono LE thanh buffer WAV."""
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        wf.writeframes(pcm_bytes)
    return buf.getvalue()


def _parse_json_reply(raw_text: str) -> Tuple[str, str, str, str]:
    txt = raw_text.strip()
    m = re.search(r"\{.*\}", txt, flags=re.S)
    if m:
        txt = m.group(0)
    obj = json.loads(txt)
    vi = str(obj.get("vi", "")).strip()
    en = str(obj.get("en", "")).strip()
    lang = str(obj.get("lang", "")).strip() or ("Tiếng Việt" if vi else "")
    return vi, en, lang, str(obj.get("src") or "")


def _call_generate_content(api_key: str, model: str, wav_b64: str, prompt: str) -> Tuple[str, str, str, str]:
    url = f"{API_BASE}/models/{model}:generateContent"
    headers = {"Content-Type": "application/json", "x-goog-api-key": api_key}
    body = {
        "contents": [{"parts": [
            {"inline_data": {"mime_type": "audio/wav", "data": wav_b64}},
            {"text": prompt},
        ]}],
        "generationConfig": {
            "temperature": 0.0,
            "responseMimeType": "application/json",
            "thinkingConfig": {"thinkingBudget": 0},
        },
    }
    resp = _http.post(url, headers=headers, json=body, timeout=20.0)
    resp.raise_for_status()
    parts = resp.json().get("candidates", [{}])[0].get("content", {}).get("parts", [])
    text = "".join(p.get("text", "") for p in parts if "text" in p)
    return _parse_json_reply(text or "{}")


def _call_interactions(api_key: str, model: str, wav_b64: str, prompt: str) -> Tuple[str, str, str, str]:
    url = f"{API_BASE}/interactions"
    headers = {"Content-Type": "application/json", "x-goog-api-key": api_key}
    body = {
        "model": model,
        "input": [
            {"type": "audio", "data": wav_b64, "mime_type": "audio/wav"},
            {"type": "text", "text": prompt},
        ],
    }
    resp = _http.post(url, headers=headers, json=body, timeout=20.0)
    resp.raise_for_status()
    data = resp.json()
    text_parts = []
    for step in data.get("steps", []):
        if step.get("type") == "model_output":
            for item in step.get("content", []):
                if item.get("type") == "text":
                    text_parts.append(item.get("text", ""))
    return _parse_json_reply("".join(text_parts) or "{}")


def gemini_stt_translate(pcm_bytes: bytes, sr: int = SAMPLE_RATE,
                         direction: str = directions.VI2EN) -> Tuple[str, str, str, str]:
    """Nhan dang tieng noi + dich, tra (vi, en, lang, src); tu dong fallback neu 503."""
    prompt = _PROMPTS[direction]
    api_key = os.getenv("GEMINI_API_KEY", "").strip()
    if not api_key:
        raise RuntimeError("Chua dat bien moi truong GEMINI_API_KEY (hoac file .env).")

    model = os.getenv("GEMINI_MODEL", "gemini-2.5-flash").strip()
    mode = os.getenv("GEMINI_API_MODE", "generate_content").strip().lower()
    wav_b64 = base64.b64encode(pcm16_to_wav_bytes(pcm_bytes, sr)).decode("ascii")

    if mode == "interactions" or model == "gemini-4-hydrogen":
        try:
            return _call_interactions(api_key, model, wav_b64, prompt)
        except requests.HTTPError as exc:
            if exc.response is not None and exc.response.status_code in (404, 429, 503):
                return _call_generate_content(api_key, "gemini-2.5-flash", wav_b64, prompt)
            raise
    return _call_generate_content(api_key, model, wav_b64, prompt)


def speak(text: str, lang: str = "en", sr: int = SAMPLE_RATE) -> bytes:
    """Doc cau (lang = "en" hoac "vi") qua giong doc chay nong -> PCM 16 kHz mono int16 LE."""
    text = text.strip()
    if not text:
        return bytes(sr // 5 * 2)

    with tempfile.TemporaryDirectory() as td:
        wav_path = os.path.join(td, "tts.wav")
        _tts_worker.synth_wav(text, wav_path, lang)
        with wave.open(wav_path, "rb") as wf:
            raw, rate, ch = wf.readframes(wf.getnframes()), wf.getframerate(), wf.getnchannels()

    arr = np.frombuffer(raw, dtype="<i2").astype(np.float64)
    if arr.size == 0:
        return bytes(sr // 5 * 2)
    if ch > 1:
        arr = arr.reshape(-1, ch).mean(axis=1)
    if rate != sr:  # Giong WinRT co the khong phai 16 kHz
        arr = resample_poly(arr, sr, rate)
    peak = float(np.max(np.abs(arr)))
    if peak > 100.0:
        arr = arr * (0.75 * 32767.0 / peak)
    return np.clip(np.round(arr), -32768, 32767).astype("<i2").tobytes()


def warm_up_loop(period_s: float = 45.0) -> None:
    """Bat san giong doc va giu ket noi Gemini mo, de cau dau tien khong bi cham."""
    for lang, word in (("en", "Ready"), ("vi", "Sẵn sàng")):
        try:
            speak(word, lang)
            print(f"[WARM] Giong doc {lang} da san sang.")
        except Exception as exc:
            print(f"[WARM] Khong bat duoc giong doc {lang}: {exc}")
    model = os.getenv("GEMINI_MODEL", "gemini-2.5-flash").strip()
    first = True
    while True:
        try:  # Chi hoi thong tin model, khong sinh noi dung
            r = _http.get(f"{API_BASE}/models/{model}", timeout=10.0,
                          headers={"x-goog-api-key": os.getenv("GEMINI_API_KEY", "").strip()})
            if first or r.status_code != 200:
                print(f"[WARM] Ket noi Gemini {model}: HTTP {r.status_code}")
            first = False
        except requests.RequestException as exc:
            print(f"[WARM] Chua noi duoc Gemini: {type(exc).__name__}")
        time.sleep(period_s)


def process_utterance_real(pcm_bytes: bytes, sr: int = SAMPLE_RATE,
                           direction: str = directions.VI2EN) -> dict:
    """Chay tron vong: tieng noi -> chuan hoa -> Gemini (STT + dich) -> giong doc.

    src_text = cau nguoi noi, out_text = ban dich (co dau), out_lang = tieng cua ban dich.
    """
    t0 = time.perf_counter()
    norm_pcm, has_signal = normalize_mic_pcm(pcm_bytes)
    vi, en, lang, src = gemini_stt_translate(norm_pcm, sr, direction) if has_signal else ("", "", "", "")
    t1 = time.perf_counter()
    src = directions.source_lang(direction, src, lang)
    src_text, out_text, out_lang = (en, vi, "vi") if src == "en" else (vi, en, "en")
    tts_pcm, tts_error = b"", ""
    if out_text:
        try:
            tts_pcm = speak(out_text, out_lang, sr)
        except RuntimeError as exc:
            if out_lang == "en":
                raise
            tts_error = str(exc)  # Thieu giong Viet: van hien chu len LCD va dashboard
    t2 = time.perf_counter()
    return {
        "mode": "gemini+tts",
        "lang": lang,
        "vi_raw": vi,
        "vi_text": strip_vn_accents(vi) or "(no speech)",
        "en_text": strip_vn_accents(en) or "(no speech)",
        "src_text": src_text,
        "out_text": out_text,
        "out_lang": out_lang,
        "lcd_text": strip_vn_accents(out_text),
        "tts_error": tts_error,
        "sample_rate": sr,
        "pcm_bytes": len(tts_pcm),
        "pcm_b64": base64.b64encode(tts_pcm).decode("ascii"),
        "stt_ms": round((t1 - t0) * 1000.0, 1),
        "mt_ms": 0.0,
        "tts_ms": round((t2 - t1) * 1000.0, 1),
        "total_ms": round((t2 - t0) * 1000.0, 1),
    }
