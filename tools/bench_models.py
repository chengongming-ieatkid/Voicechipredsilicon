#!/usr/bin/env python3
"""So sanh cac model Gemini tren cung bo cau tieng Viet: do tre, do dung, on nen.

Chay (can GEMINI_API_KEY trong .env):
  python tools/bench_models.py
  python tools/bench_models.py --rounds 3 --prompt both
  python tools/bench_models.py --models gemini-3.5-flash-lite,gemini-3.6-flash
Ket qua: in bang ra man hinh va luu vao build/bench/.
"""
from __future__ import annotations

import argparse, base64, csv, json, os, re, statistics, sys, time, wave
from concurrent.futures import ThreadPoolExecutor

import numpy as np
import requests

ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT_DIR)
from server import load_dotenv
from services import real_ai

VOICE_DIR = os.path.join(ROOT_DIR, "tests", "voices")
OUT_DIR = os.path.join(ROOT_DIR, "build", "bench")
DEFAULT_MODELS = ("gemini-2.5-flash,gemini-3.1-flash-lite,gemini-3.5-flash-lite,"
                  "gemini-3.6-flash,gemini-3.8-flash")
# Thu lan luot tu nhanh nhat; model tra HTTP 400 thi thu muc ke tiep.
THINKING = [("budget=0", {"thinkingBudget": 0}), ("minimal", {"thinkingLevel": "minimal"}),
            ("low", {"thinkingLevel": "low"}), ("mac dinh", None)]
SHORT_PROMPT = (
    "Transcribe the Vietnamese speech (any regional accent) into \"vi\" and translate it "
    "faithfully into natural English into \"en\". If there is no intelligible speech, return "
    "empty strings; never guess. Return ONLY JSON: {\"vi\": \"...\", \"en\": \"...\"}."
)
FPGA_WAIT_S = 0.7    # VAD_V2 cho im 700 ms
PLAY_START_S = 0.12  # TTS SAPI5 ~20 ms + dem loa 100 ms


class ApiError(Exception):
    def __init__(self, code: int, msg: str) -> None:
        super().__init__(f"HTTP {code}: {msg}" if code else msg)
        self.code = code


def call(sess, key: str, model: str, prompt: str, thinking, wav_b64: str):
    """Goi 1 lan, tra (giay, vi, en, model thuc su tra loi)."""
    gen = {"temperature": 0.0, "responseMimeType": "application/json"}
    if thinking is not None:
        gen["thinkingConfig"] = thinking
    body = {"contents": [{"parts": [
        {"inline_data": {"mime_type": "audio/wav", "data": wav_b64}}, {"text": prompt}]}],
        "generationConfig": gen}
    t0 = time.perf_counter()
    try:
        r = sess.post(f"{real_ai.API_BASE}/models/{model}:generateContent",
                      headers={"x-goog-api-key": key}, json=body, timeout=20.0)
    except requests.RequestException as exc:
        raise ApiError(0, type(exc).__name__) from exc
    dt = time.perf_counter() - t0
    if r.status_code != 200:
        try:
            msg = r.json()["error"]["message"]
        except Exception:
            msg = r.reason or ""
        raise ApiError(r.status_code, " ".join(str(msg).split())[:140])
    try:
        d = r.json()
        parts = d["candidates"][0]["content"]["parts"]
        vi, en, *_ = real_ai._parse_json_reply("".join(p.get("text", "") for p in parts if not p.get("thought")))
    except Exception as exc:
        raise ApiError(0, f"JSON tra ve sai dang ({type(exc).__name__})") from exc
    return dt, vi, en, str(d.get("modelVersion", "?"))


def call_retry_429(*args):
    """429 = het luot/phut: cho roi goi lai, thoi gian cho KHONG tinh vao do tre."""
    for wait in (20, 40, None):
        try:
            return call(*args)
        except ApiError as exc:
            if exc.code != 429 or wait is None:
                raise
            print(f"    het luot (429), cho {wait} s...", flush=True)
            time.sleep(wait)


def is_correct(en: str, keys: list[str]) -> bool:
    """Moi nhom 'a|b' phai co it nhat 1 tu xuat hien o dau tu trong cau dich."""
    low = en.lower().replace(",", "").replace(".", "")
    return all(re.search(rf"\b(?:{k})", low) for k in keys)


def load_cases(voice_dir: str) -> list[dict]:
    with open(os.path.join(voice_dir, "cases.json"), encoding="utf-8") as fh:
        cases = json.load(fh)
    for c in cases:
        with wave.open(os.path.join(voice_dir, c["wav"]), "rb") as wf:
            if (wf.getframerate(), wf.getnchannels(), wf.getsampwidth()) != (16000, 1, 2):
                sys.exit(f"{c['wav']}: can WAV 16 kHz mono 16-bit")
            c["pcm"] = wf.readframes(wf.getnframes())
    noise = np.random.default_rng(7).normal(0, 60, 24000).astype("<i2").tobytes()
    cases.append({"wav": "(chi on nen)", "vi": "", "en_keys": None, "pcm": noise})
    for c in cases:  # Xu ly y het duong chay that
        pcm, _ = real_ai.normalize_mic_pcm(c["pcm"])
        c["b64"] = base64.b64encode(real_ai.pcm16_to_wav_bytes(pcm)).decode("ascii")
    return cases


def probe(sess, key, model, prompt, wav_b64):
    """Tim muc thinking nhanh nhat model chap nhan; dong thoi lam nong ket noi."""
    err = None
    for name, cfg in THINKING:
        try:
            call_retry_429(sess, key, model, prompt, cfg, wav_b64)
            return name, cfg
        except ApiError as exc:
            err = exc
            if exc.code != 400:
                break
    raise err


def table(rows: list[list[str]]) -> str:
    w = [max(len(r[i]) for r in rows) for i in range(len(rows[0]))]
    lines = ["| " + " | ".join(c.ljust(w[i]) for i, c in enumerate(r)) + " |" for r in rows]
    lines.insert(1, "|" + "|".join("-" * (x + 2) for x in w) + "|")
    return "\n".join(lines)


def main() -> int:
    for s in (sys.stdout, sys.stderr):
        if hasattr(s, "reconfigure"):
            s.reconfigure(encoding="utf-8", errors="replace")
    ap = argparse.ArgumentParser(description="So sanh cac model Gemini cho VoiceBridge")
    ap.add_argument("--models", default=DEFAULT_MODELS, help="Danh sach model, cach nhau dau phay")
    ap.add_argument("--rounds", type=int, default=2, help="So lan lap moi cau (mac dinh 2)")
    ap.add_argument("--prompt", choices=("current", "short", "both"), default="current")
    ap.add_argument("--delay", type=float, default=2.0, help="Nghi giua 2 lan goi, giay")
    ap.add_argument("--sequential", action="store_true",
                    help="Do tung model mot (lau hon, dung khi mang yeu)")
    ap.add_argument("--voices", default=VOICE_DIR, help="Thu muc chua cases.json + WAV")
    a = ap.parse_args()
    if a.rounds < 1:
        ap.error("--rounds phai >= 1")

    load_dotenv(os.path.join(ROOT_DIR, ".env"))
    key = os.getenv("GEMINI_API_KEY", "").strip()
    if not key or key.startswith("your_"):
        print("Chua co GEMINI_API_KEY that trong .env, khong do duoc.")
        return 1
    cases = load_cases(a.voices)
    prompts = {"current": real_ai._PROMPT, "short": SHORT_PROMPT}
    names = ["current", "short"] if a.prompt == "both" else [a.prompt]
    models = [m.strip() for m in a.models.split(",") if m.strip()]
    print(f"Toi da {len(models) * len(names) * len(cases) * a.rounds} lan goi do + cac lan goi thu.")

    def bench_model(m: str):
        """Do het 1 model tren 1 luong rieng (gioi han luot/phut tinh theo tung model)."""
        runs, failed = [], []
        for p in names:
            sess = requests.Session()
            try:
                tname, cfg = probe(sess, key, m, prompts[p], cases[0]["b64"])
                print(f"[OK]  {m} | prompt {p} | thinking {tname}", flush=True)
                runs.append({"model": m, "prompt": p, "tname": tname, "cfg": cfg, "sess": sess, "res": []})
            except ApiError as exc:
                print(f"[BO]  {m} | prompt {p}: {exc}", flush=True)
                failed.append((m, p, str(exc)))
            time.sleep(a.delay)
        for rnd in range(a.rounds):
            for c in cases:
                for r in runs:
                    rec = {"model": m, "prompt": r["prompt"], "round": rnd + 1, "wav": c["wav"],
                           "ms": "", "ok": False, "vi": "", "en": "", "served_by": "", "error": ""}
                    try:
                        dt, vi, en, ver = call_retry_429(r["sess"], key, m, prompts[r["prompt"]], r["cfg"], c["b64"])
                        ok = (not en) if c["en_keys"] is None else is_correct(en, c["en_keys"])
                        rec.update(ms=round(dt * 1000), ok=ok, vi=vi, en=en, served_by=ver)
                    except ApiError as exc:
                        rec["error"] = str(exc)
                    r["res"].append(rec)
                    print(f"  {m:<24} {c['wav']:<20} {str(rec['ms']):>5} ms "
                          f"{'DUNG' if rec['ok'] else 'SAI '} {rec['en'] or rec['error'] or '(rong)'}", flush=True)
                    time.sleep(a.delay)
        return runs, failed

    with ThreadPoolExecutor(max_workers=1 if a.sequential else max(1, len(models))) as pool:
        results = list(pool.map(bench_model, models))
    runs = [r for rs, _ in results for r in rs]
    failed = [f for _, fs in results for f in fs]
    detail = [x for r in runs for x in r["res"]]

    rows = []
    for r in runs:
        sp = [x for x in r["res"] if x["wav"] != "(chi on nen)"]
        nz = [x for x in r["res"] if x["wav"] == "(chi on nen)"]
        ms = [x["ms"] for x in sp if x["ms"] != ""]
        med = statistics.median(ms) if ms else None
        served = sorted({x["served_by"] for x in r["res"] if x["served_by"]})
        rows.append((med if med is not None else 1e9, [
            r["model"], r["prompt"], r["tname"], ",".join(served) or "-",
            f"{med / 1000:.2f}" if ms else "-", f"{max(ms) / 1000:.2f}" if ms else "-",
            f"{med / 1000 + FPGA_WAIT_S + PLAY_START_S:.2f}" if ms else "-",
            f"{sum(x['ok'] for x in sp)}/{len(sp)}", f"{sum(x['ok'] for x in nz)}/{len(nz)}",
            str(sum(bool(x["error"]) for x in r["res"]))]))
    head = ["Model", "Prompt", "Thinking", "Model tra loi", "Giua (s)", "Cham nhat (s)",
            "Uoc tinh toi loa (s)", "Dich dung", "Bo qua on", "Loi"]
    out = table([head] + [x[1] for x in sorted(rows, key=lambda x: x[0])]) if rows else "(khong model nao chay duoc)"
    out += "".join(f"\n- BO {m} ({p}): {e}" for m, p, e in failed)
    out += (f"\n\nUoc tinh toi loa = thoi gian giua + {FPGA_WAIT_S} s cho im + {PLAY_START_S} s TTS va dem loa."
            "\n'Dich dung' cham theo tu khoa: doc lai cot 'en' trong CSV truoc khi chot model.")
    print("\n" + out)

    os.makedirs(OUT_DIR, exist_ok=True)
    base = os.path.join(OUT_DIR, time.strftime("bench_%Y%m%d_%H%M%S"))
    with open(base + ".md", "w", encoding="utf-8") as fh:
        fh.write(out + "\n")
    with open(base + ".csv", "w", encoding="utf-8-sig", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=["model", "prompt", "round", "wav", "ms", "ok", "vi", "en", "served_by", "error"])
        w.writeheader()
        w.writerows(detail)
    print(f"Da luu: {base}.md va .csv")
    return 0 if rows else 1


if __name__ == "__main__":
    sys.exit(main())
