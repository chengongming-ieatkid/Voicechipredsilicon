"""Dich vu AI that: Viet <-> Anh tu nhan biet chieu, toi uu do tre thap.

1) Goi thang REST Gemini, giu ket noi mo; GEMINI_API_MODE=interactions dung Interactions API
   (tu fallback sang gemini-2.5-flash neu model qua tai).
2) Giong Anh: Windows SAPI5 chay nong san (~20-40 ms/cau); giong Viet: services/vi_tts.py.
KHONG dat API key trong ma nguon; doc tu bien moi truong hoac file .env cuc bo.
"""
from __future__ import annotations

import atexit, base64, io, json, os, re, subprocess, sys, tempfile, threading, time, unicodedata, wave
from typing import Optional, Tuple

import numpy as np
import requests

from services.mac_tts import MacSayTTS
from services.prompt import TWO_WAY_PROMPT as _PROMPT
from services.two_way import is_to_vi, label, untranslated
from services.vi_tts import keep_warm, tts_vi_pcm

SAMPLE_RATE = 16000
API_BASE = "https://generativelanguage.googleapis.com/v1beta"

_WARM_SAPI_SCRIPT = r"""
Add-Type -AssemblyName System.Speech
$s = New-Object System.Speech.Synthesis.SpeechSynthesizer
$en = $s.GetInstalledVoices() | Where-Object { $_.VoiceInfo.Culture.Name -like 'en-*' } | Select-Object -First 1
if ($en) { $s.SelectVoice($en.VoiceInfo.Name) }
$s.Rate = 0
$fmt = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo(
    16000,
    [System.Speech.AudioFormat.AudioBitsPerSample]::Sixteen,
    [System.Speech.AudioFormat.AudioChannel]::Mono
)
[Console]::Out.WriteLine("READY")
[Console]::Out.Flush()
while ($true) {
    $line = [Console]::In.ReadLine()
    if ($null -eq $line -or $line -eq "__EXIT__") { break }
    try {
        $req = $line | ConvertFrom-Json
        $s.SetOutputToWaveFile($req.wav, $fmt)
        $s.Speak([string]$req.text)
        $s.SetOutputToNull()
        [Console]::Out.WriteLine("OK")
    } catch {
        [Console]::Out.WriteLine("ERR:" + $_.Exception.Message)
    }
    [Console]::Out.Flush()
}
$s.Dispose()
"""


class _WarmSapiTTS:
    """Giu 1 tien trinh PowerShell/SAPI5 chay nong de tranh tre khoi dong .NET."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._proc: Optional[subprocess.Popen] = None
        atexit.register(self.close)

    def _ensure_started(self) -> None:
        if self._proc is not None and self._proc.poll() is None:
            return
        self._proc = subprocess.Popen(
            ["powershell", "-NoProfile", "-Command", _WARM_SAPI_SCRIPT],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8", bufsize=1,
        )
        assert self._proc.stdout is not None
        ready = self._proc.stdout.readline().strip()
        if ready != "READY":
            err = self._proc.stderr.read() if self._proc.stderr else ""
            self.close()
            raise RuntimeError(f"Khong khoi dong duoc SAPI5 worker: {ready} {err}")

    def synth_wav(self, text: str, wav_path: str) -> None:
        with self._lock:
            self._ensure_started()
            assert self._proc is not None and self._proc.stdin and self._proc.stdout
            self._proc.stdin.write(json.dumps({"text": text, "wav": wav_path}, ensure_ascii=True) + "\n")
            self._proc.stdin.flush()
            reply = self._proc.stdout.readline().strip()
            if reply != "OK":
                self.close()
                raise RuntimeError(f"SAPI5 worker loi: {reply}")

    def close(self) -> None:
        if self._proc is None:
            return
        try:
            if self._proc.stdin and self._proc.poll() is None:
                self._proc.stdin.write("__EXIT__\n"); self._proc.stdin.flush()
            self._proc.wait(timeout=2)
        except Exception:
            self._proc.kill()
        self._proc = None


_sapi_worker = MacSayTTS() if sys.platform == "darwin" else _WarmSapiTTS()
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
        wf.setnchannels(1); wf.setsampwidth(2); wf.setframerate(sr)
        wf.writeframes(pcm_bytes)
    return buf.getvalue()


def _parse_json_reply(raw_text: str) -> Tuple[str, str, str]:
    txt = raw_text.strip()
    m = re.search(r"\{.*\}", txt, flags=re.S)
    obj = json.loads(m.group(0) if m else txt)
    src = str(obj.get("source_text", obj.get("vi", ""))).strip()
    dst = str(obj.get("translated_text", obj.get("en", ""))).strip()
    return src, dst, label(str(obj.get("lang", "")), str(obj.get("target_lang", "")), bool(src))


def _translate_text(text: str, to_vi: bool) -> str:
    """Goi lai bang chu khi Gemini quen dich (chi ton them thoi gian o cau bi loi)."""
    model = os.getenv("GEMINI_MODEL", "gemini-2.5-flash").strip()
    body = {"contents": [{"parts": [{"text": f"Translate into natural {'Vietnamese' if to_vi else 'English'}. "
                                             f"Return only the translation.\n\n{text}"}]}],
            "generationConfig": {"temperature": 0.0, "thinkingConfig": {"thinkingBudget": 0}}}
    r = _http.post(f"{API_BASE}/models/{model}:generateContent", json=body, timeout=8.0,
                   headers={"x-goog-api-key": os.getenv("GEMINI_API_KEY", "").strip()})
    r.raise_for_status()
    return "".join(p.get("text", "") for p in r.json()["candidates"][0]["content"]["parts"]).strip()


def _call_generate_content(api_key: str, model: str, wav_b64: str) -> Tuple[str, str, str]:
    url = f"{API_BASE}/models/{model}:generateContent"
    headers = {"Content-Type": "application/json", "x-goog-api-key": api_key}
    body = {
        "contents": [{"parts": [
            {"inline_data": {"mime_type": "audio/wav", "data": wav_b64}},
            {"text": _PROMPT},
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


def _call_interactions(api_key: str, model: str, wav_b64: str) -> Tuple[str, str, str]:
    url = f"{API_BASE}/interactions"
    headers = {"Content-Type": "application/json", "x-goog-api-key": api_key}
    body = {"model": model, "input": [
        {"type": "audio", "data": wav_b64, "mime_type": "audio/wav"},
        {"type": "text", "text": _PROMPT},
    ]}
    resp = _http.post(url, headers=headers, json=body, timeout=20.0)
    resp.raise_for_status()
    text_parts = [
        item.get("text", "")
        for step in resp.json().get("steps", []) if step.get("type") == "model_output"
        for item in step.get("content", []) if item.get("type") == "text"
    ]
    return _parse_json_reply("".join(text_parts) or "{}")


def gemini_stt_translate(pcm_bytes: bytes, sr: int = SAMPLE_RATE) -> Tuple[str, str, str]:
    """Nhan dang tieng Viet + dich sang tieng Anh, tu dong fallback neu 503."""
    api_key = os.getenv("GEMINI_API_KEY", "").strip()
    if not api_key:
        raise RuntimeError("Chua dat bien moi truong GEMINI_API_KEY (hoac file .env).")
    model = os.getenv("GEMINI_MODEL", "gemini-2.5-flash").strip()
    mode = os.getenv("GEMINI_API_MODE", "generate_content").strip().lower()
    wav_b64 = base64.b64encode(pcm16_to_wav_bytes(pcm_bytes, sr)).decode("ascii")
    if mode == "interactions" or model == "gemini-4-hydrogen":
        try:
            return _call_interactions(api_key, model, wav_b64)
        except requests.HTTPError as exc:
            if exc.response is not None and exc.response.status_code in (404, 429, 503):
                return _call_generate_content(api_key, "gemini-2.5-flash", wav_b64)
            raise
    return _call_generate_content(api_key, model, wav_b64)


def sapi5_tts_en(en_text: str, sr: int = SAMPLE_RATE) -> bytes:
    """Doc cau tieng Anh qua SAPI5 worker chay nong -> PCM 16 kHz mono int16 LE."""
    text = en_text.strip()
    if not text:
        return bytes(sr // 5 * 2)
    with tempfile.TemporaryDirectory() as td:
        wav_path = os.path.join(td, "tts.wav")
        _sapi_worker.synth_wav(text, wav_path)
        with wave.open(wav_path, "rb") as wf:
            raw = wf.readframes(wf.getnframes())
    arr = np.frombuffer(raw, dtype="<i2").astype(np.float64)
    if arr.size == 0:
        return bytes(sr // 5 * 2)
    peak = float(np.max(np.abs(arr)))
    if peak > 100.0:
        arr = arr * (0.75 * 32767.0 / peak)
    return np.clip(np.round(arr), -32768, 32767).astype("<i2").tobytes()


def warm_up_loop(period_s: float = 45.0) -> None:
    """Bat san giong doc va giu ket noi Gemini mo, de cau dau tien khong bi cham."""
    try:
        sapi5_tts_en("Ready")
        print("[WARM] Giong doc da san sang.")
    except Exception as exc:
        print(f"[WARM] Khong bat duoc giong doc: {type(exc).__name__}: {exc}")
    model = os.getenv("GEMINI_MODEL", "gemini-2.5-flash").strip()
    first = True
    tts_vi_pcm("Sẵn sàng")
    while True:
        try:  # Chi hoi thong tin model, khong sinh noi dung
            r = _http.get(f"{API_BASE}/models/{model}", timeout=10.0,
                          headers={"x-goog-api-key": os.getenv("GEMINI_API_KEY", "").strip()})
            if first or r.status_code != 200:
                print(f"[WARM] Ket noi Gemini {model}: HTTP {r.status_code}")
            first = False
        except requests.RequestException as exc:
            print(f"[WARM] Chua noi duoc Gemini: {type(exc).__name__}")
        keep_warm()
        time.sleep(period_s)


def process_utterance_real(pcm_bytes: bytes, sr: int = SAMPLE_RATE) -> dict:
    """Chay tron vong: Audio Viet -> chuan hoa -> Gemini (STT + Dich) -> SAPI5 TTS nong."""
    t0 = time.perf_counter()
    norm_pcm, has_signal = normalize_mic_pcm(pcm_bytes)
    if not has_signal:
        return {
            "mode": "gemini+sapi5", "lang": "", "vi_raw": "", "vi_text": "(no speech)",
            "en_text": "(no speech)", "sample_rate": sr, "pcm_bytes": 0,
            "pcm_b64": "", "stt_ms": 0.0, "mt_ms": 0.0, "tts_ms": 0.0, "total_ms": 0.0,
        }
    vi_raw, out_raw, lang = gemini_stt_translate(norm_pcm, sr)
    to_vi = is_to_vi(lang)
    if untranslated(vi_raw, out_raw):
        print(f"[AI] Gemini chua dich, goi lai: {vi_raw}")
        try:
            out_raw = _translate_text(vi_raw, to_vi) or out_raw
        except (requests.RequestException, KeyError, IndexError) as exc:
            print(f"[AI] Goi lai loi: {type(exc).__name__}")
    t1 = time.perf_counter()
    if not out_raw.strip():
        tts_pcm = b""
    elif to_vi:
        tts_pcm = tts_vi_pcm(out_raw, sr)
    else:
        tts_pcm = sapi5_tts_en(out_raw, sr)
    t2 = time.perf_counter()

    lcd_text = strip_vn_accents(out_raw) or "(no speech)"
    return {
        "mode": "gemini+tts2way",
        "lang": lang,
        "target_lang": "vi" if to_vi else "en",
        "vi_raw": vi_raw,
        "vi_text": strip_vn_accents(vi_raw) or "(no speech)",
        "en_text": (out_raw.strip() if to_vi else lcd_text) or "(no speech)",
        "lcd_text": lcd_text,
        "sample_rate": sr,
        "pcm_bytes": len(tts_pcm),
        "pcm_b64": base64.b64encode(tts_pcm).decode("ascii"),
        "stt_ms": round((t1 - t0) * 1000.0, 1),
        "mt_ms": 0.0,
        "tts_ms": round((t2 - t1) * 1000.0, 1),
        "total_ms": round((t2 - t0) * 1000.0, 1),
    }
