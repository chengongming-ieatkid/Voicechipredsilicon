#!/usr/bin/env python3
"""FastAPI backend cho VoiceBridge Chip Challenge 2026 (bind 127.0.0.1).

Tu dong nap file .env cuc bo (khong luu API key trong ma nguon).
Chay:
  python server.py --port 8000
"""
from __future__ import annotations

import argparse, os, sys, threading

from fastapi import FastAPI, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import HTMLResponse
import uvicorn

ROOT_DIR = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, ROOT_DIR)


def load_dotenv(path: str) -> None:
    """Nap cac cap KEY=VALUE tu file .env vao os.environ (khong ghi de bien san co)."""
    if not os.path.exists(path):
        return
    with open(path, "r", encoding="utf-8") as fh:
        for raw in fh:
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            k = k.strip()
            v = v.strip().strip('"').strip("'")
            if k and k not in os.environ:
                os.environ[k] = v


load_dotenv(os.path.join(ROOT_DIR, ".env"))

from services import directions
from services.dashboard_state import DashboardStore
from services.mock_ai import process_utterance as process_mock
from services.real_ai import process_utterance_real, warm_up_loop

app = FastAPI(title="VoiceBridge Local Server", version="1.3")
store = DashboardStore()
DASHBOARD_PATH = os.path.join(ROOT_DIR, "static", "dashboard.html")


def current_engine() -> str:
    return "mock" if use_mock_mode() else f"gemini({os.getenv('GEMINI_MODEL', 'gemini-2.5-flash')})+sapi5"


def use_mock_mode() -> bool:
    env_mock = os.getenv("MOCK_AI", "").strip()
    if env_mock == "1":
        return True
    if env_mock == "0":
        return False
    return not bool(os.getenv("GEMINI_API_KEY", "").strip())


@app.get("/", response_class=HTMLResponse)
def dashboard() -> HTMLResponse:
    if not os.path.exists(DASHBOARD_PATH):
        raise HTTPException(status_code=404, detail="Khong tim thay static/dashboard.html")
    with open(DASHBOARD_PATH, "r", encoding="utf-8") as fh:
        return HTMLResponse(fh.read())


@app.get("/health")
def health() -> dict:
    mock = use_mock_mode()
    return {
        "status": "ok",
        "mock_ai": "1" if mock else "0",
        "engine": current_engine(),
    }


@app.get("/api/state")
def api_state() -> dict:
    return store.snapshot(current_engine())


@app.post("/api/telemetry")
async def api_telemetry(request: Request) -> dict:
    payload = await request.json()
    if isinstance(payload, dict):
        utt = payload.pop("utterance", None)
        if isinstance(utt, dict):
            store.add_utterance(**utt)
        store.update_telemetry(payload)
    return {"ok": True}


@app.post("/api/clear")
def api_clear() -> dict:
    store.clear()
    return {"ok": True}


@app.post("/translate")
async def translate(request: Request, history: int = 1, direction: str = directions.VI2EN) -> dict:
    pcm_bytes = await request.body()
    if len(pcm_bytes) < 2:
        raise HTTPException(status_code=400, detail="PCM body rong hoac qua ngan")
    if direction not in directions.ALL:
        raise HTTPException(status_code=400, detail=f"direction phai la mot trong {directions.ALL}")
    try:
        # Chay tren luong rieng: goi Gemini khong lam dung dashboard va ban dich som khac
        engine = process_mock if use_mock_mode() else process_utterance_real
        result = await run_in_threadpool(engine, pcm_bytes, 16000, direction)
        if history and result.get("out_text"):
            store.add_utterance(
                lang=str(result.get("lang") or "Tiếng Việt"),
                src_text=str(result.get("src_text", "")),
                out_text=str(result.get("out_text", "")),
                out_lang=str(result.get("out_lang", "en")),
                stt_ms=float(result.get("stt_ms", 0.0)),
                tts_ms=float(result.get("tts_ms", 0.0)),
                total_ms=float(result.get("total_ms", 0.0)),
                dur_s=len(pcm_bytes) / 32000.0,
            )
        return result
    except Exception as exc:
        raise HTTPException(status_code=500, detail=str(exc)) from exc


def build_argparser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description="FastAPI server cuc bo cho VoiceBridge (127.0.0.1)")
    p.add_argument("--port", type=int, default=8000, help="Cong lang nghe (mac dinh 8000)")
    return p


def main() -> int:
    args = build_argparser().parse_args()
    mode_str = "MOCK_AI (offline)" if use_mock_mode() else (
        f"REAL AI ({os.getenv('GEMINI_MODEL', 'gemini-2.5-flash')} + giong doc may tinh)"
    )
    print(f"Live Dashboard: http://127.0.0.1:{args.port} | Che do: {mode_str}")
    if not use_mock_mode():
        threading.Thread(target=warm_up_loop, daemon=True).start()
    uvicorn.run(app, host="127.0.0.1", port=args.port, log_level="info")
    return 0


if __name__ == "__main__":
    sys.exit(main())
