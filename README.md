# VoiceBridge — Chip Challenge 2026 (Stage 1)

Real-time **Vietnamese ⇄ English** voice translator built on a **Digilent Basys 3 FPGA** (`XC7A35T-1CPG236C` @ 100 MHz, **100% pure Verilog-2001 RTL — zero Vivado IP, zero soft CPU**) paired with a local Windows Python FastAPI backend (**Gemini 2.5 Flash** STT+Translation with 3-region Vietnamese dialect & ethnic-language support + warm **Windows SAPI5** English TTS + **Live Demo Dashboard**).

> **For AI Agents (Claude / Copilot / Antigravity) taking over this repository:**
> Read this `README.md` for architecture, pinout, protocol, and hard constraints, then read [`HANDOFF.md`](HANDOFF.md) for current live status, verified measurements, solved pitfalls, and the prioritized Next Steps list.

---

## 1. Scope & Stage 1 Requirements

- **Goal:** Speak Vietnamese (Northern / Central / Southern dialects, plus common ethnic minority languages in Vietnam) into an I2S MEMS microphone → FPGA performs real-time audio capture, DC removal, gain, energy VAD, and 300 ms pre-roll buffering → PC translates to English & synthesizes speech → FPGA plays English audio through an I2S speaker, scrolls translated text on LCD1602 (2 s/line), displays end-to-end latency (ms) on 7-segment LEDs, and streams live telemetry to a local Web Dashboard.
- **Scope:** Stage 1 only (over 90% of Artix-7 LUTs remain free for Stage 2 expansion).
- **Stage 1 Scoring Rubric (100 pts + 5 bonus):**
  - Working end-to-end demo, no freeze (30 pts)
  - Translation accuracy: 5 sentences × 4 pts (20 pts)
  - Response speed (avg of 5 sentences, speech end → speaker start): **≤ 3 s = 10 pts** (3–5 s = 6, 5–8 s = 3, > 8 s = 0)
  - Hardware polish & audio/LCD clarity (15 pts)
  - Creativity / extra features (10 pts)
  - Presentation & Q&A by all members (15 pts)
  - **Bonus (+5 pts):** Hands-free automatic voice detection (no button press) + noise filtering.
- **Hard Constraints:**
  - Pure **Verilog-2001**, single **100 MHz** clock domain, synchronous reset, clock-enable for slow logic, no latches, no `#delay` in RTL, no Vivado IP cores, no MicroBlaze/CPU.
  - BRAM inferred from synchronous-read `reg` arrays (no reset on memory arrays).
  - Every source file kept strictly **`< 300` lines**.
  - Free-tier / no-credit-card AI stack (`GEMINI_API_KEY` in local `.env` + local Windows SAPI5 TTS + offline `MOCK_AI=1` fallback).

---

## 2. System Architecture & Dataflow

```text
[INMP441 Mic (I2S 24-bit)]
        │ (JA1..JA3, L/R=GND)
        ▼
┌─────────────────── Basys 3 FPGA (100 MHz, Pure Verilog-2001) ───────────────────┐
│ i2s_clkgen (BCLK≈1.0204 MHz, LRCLK≈15.944 kHz) — shared by RX & TX             │
│ i2s_rx ──► dc_blocker (24b→16b) ──► gain_sat (SW[3:2]) ──► vu_meter (10 ms)    │
│                                           │                     │               │
│                                           ▼                     ▼               │
│                                   mic_ring_uplink ◄─────── energy_vad (SW[1:0], │
│                                   (16 KB BRAM: 50×320 B,       SW[4]+BTNC)      │
│                                    300 ms pre-roll)                             │
│                                           │                                     │
│                                           ▼                                     │
│   frame_rx ◄── uart_rx (2 Mbps)    proto_handler ──► frame_tx ──► uart_tx       │
│      │                             (FSM + STATUS 20 ms + EVENT + CTRL)          │
│      ├──► pcm_fifo (32 KB BRAM) ──► spk_player ──► i2s_tx ──► [MAX98357A Spk]   │
│      ├──► lcd1602 (I2C 100 kHz, 0x27) ──────────────────────► [LCD1602]         │
│      └──► seg7 (hex err / decimal E2E ms) + LED[15:0] (FSM + VU)                │
└──────────────────────────────────┬──────────────────────────────▲───────────────┘
                                   │ USB-UART 2,000,000 baud 8N1  │
                                   ▼                              │
┌─────────────────────── Windows PC (Python 3.14) ────────────────┴───────────────┐
│ uart_bridge.py                                                                  │
│  • FrameParser (timeout=0.10 s for Windows FTDI 16 ms latency timer)            │
│  • CreditController for AUDIO_DOWN, non-blocking 2 s/line LCD vertical scroll   │
│  • Saves latest utterance to build/last_utt.wav + logs Peak/RMS/drops           │
│  • Background TelemetryClient ──► POST /api/telemetry                           │
│                                   │                                             │
│                                   ▼ HTTP (127.0.0.1:8000)                       │
│ server.py (FastAPI) ──► services/real_ai.py (normalize_mic_pcm + Gemini 2.5     │
│  │                       Flash JSON {"vi","en","lang"} + warm SAPI5 TTS)        │
│  └──► static/dashboard.html (Live Demo Dashboard at http://127.0.0.1:8000)      │
└─────────────────────────────────────────────────────────────────────────────────┘
```

---

## 3. Hardware Pinout, Switches & Buttons (Basys 3 `XC7A35T-1CPG236C`)

All I/O pins use **`IOSTANDARD LVCMOS33`** (3.3 V). Set jumper **`JP1 = JTAG`** when programming via Vivado.

| Peripheral | Protocol / Spec | Basys 3 Pins (`constr/basys3.xdc`) | Hardware Notes |
| :--- | :--- | :--- | :--- |
| **Clock** | 100 MHz oscillator | `clk = W5` | Single clock domain |
| **Mic INMP441** | I2S Philips 24-bit MSB-first (`MIC_SLOT=0`, `I2S_DELAY=1`) | **JA top row:** `JA1(J1)=SCK`, `JA2(L2)=WS`, `JA3(J2)=SD`, `JA5=GND`, `JA6=3.3V` | **`L/R` MUST connect to `GND`** (floating/3.3 V outputs all zeros in left slot) |
| **Speaker MAX98357A** | I2S Philips 16-bit dual-slot (same sample L & R) | **JB top row:** `JB1(A14)=BCLK`, `JB2(A16)=LRC`, `JB3(B15)=DIN`, `JB4(B16)=SD_MODE`, `JB5=GND`, `JB6=3.3V` | `SD_MODE = 1` enables amp |
| **LCD1602 (PCF8574)** | I2C 100 kHz, `LCD_ADDR=7'h27`, write-only ignore ACK | **JC:** `JC1(K17)=SCL`, `JC2(M18)=SDA` (`PULLUP true`), `JC5=GND`, `JC6=3.3V` | `P0=RS, P1=RW, P2=EN, P3=BL, P4..P7=D4..D7`; press `BTNL` if hot-plugged |
| **USB-UART** | 8N1, **2,000,000 baud** (`CLKS_PER_BIT=50`) | `RsRx = B18` (in), `RsTx = A18` (out) | FTDI dual-channel USB serial (`COM16` / `COM18` on Windows) |

### Switches `SW[15:0]` (left to right on board)

| Switches | Function | Values |
| :--- | :--- | :--- |
| **`SW[15:12]`** | Operating Mode | `0` VoiceBridge full · `1` UART echo · `2` Sin 440 Hz · `3` VU meter · `4` Mic→UART WAV · `5` UART→Speaker · `6` LCD test · `7` Mic→Speaker (-12 dB) |
| **`SW[11:7]`** | Reserved / Unused | Keep DOWN (`0`) |
| **`SW[6:5]`** | Translation direction (read by the PC from `STATUS`, no reflash needed) | `00` Vietnamese → English · `01` (SW5 up) auto-detect both ways · `1x` (SW6 up) English → Vietnamese |
| **`SW[4]`** | VAD / PTT Select | **`0` (DOWN) = Auto Energy VAD** (hands-free) · `1` (UP) = Bypass VAD, hold `BTNC` to speak |
| **`SW[3:2]`** | Mic Gain (saturated left shift) | `00` ×1 · `01` ×2 · `10` ×4 · `11` ×8 |
| **`SW[1:0]`** | Energy VAD Threshold (`avg \|x\|` / 10 ms) | `00` 150 · `01` 350 · `10` 700 · `11` 1400 |

- **Recommended Auto VAD switch setup:**
  - Quiet room: `SW2=1, SW0=1` (all others `0`) → Mode 0, Auto VAD, Gain ×2, Thresh 350.
  - Typical room (with ~100–200 noise floor): **`SW3=1, SW1=1`** (all others `0`) → Mode 0, Auto VAD, Gain ×4, Thresh 700.
  - Quick calibration: switch to **Mode 3** (`SW13=1, SW12=1`) to read live mic energy on the 7-segment display.
- **Buttons:** `BTNU` volume up (`vol_atten` 5→0, default 1) · `BTND` volume down (0→5) · `BTNL` synchronous reset + LCD re-init · `BTNR` clear error counters & exit `SHOW_MS` · `BTNC` push-to-talk (only when `SW4=1`).
- **LEDs in Mode 0:** `LED[15:11]` one-hot `ERROR, SPEAK, THINK, LISTEN, IDLE`; `LED[10]` `lcd_init_done`; `LED[9]` `i2c_nack`; `LED[8]` `rx_frame_toggle`; `LED[7:0]` mic VU bar.
- **7-Segment:** Default hex `{crc_err[7:0], underrun[7:0]}`; switches to decimal ms on `CTRL SHOW_MS` (or live mic energy in Mode 3).

---

## 4. Bidirectional UART Framed Protocol (2 Mbps, 8N1)

```text
+------+------+------+-----+-------+-------+------------------+------+
| 0xA5 | 0x5A | TYPE | SEQ | LEN_H | LEN_L | PAYLOAD 0..1024B | CRC8 |
+------+------+------+-----+-------+-------+------------------+------+
```

- **CRC8:** Polynomial `0x07`, init `0x00`, MSB-first, computed over `TYPE .. PAYLOAD`.
- **Endianness:** Multi-byte protocol fields are **big-endian**; PCM int16 samples are **little-endian**.
- **Error recovery:** On bad CRC or `LEN > 1024`, drop frame and resync from `0xA5`; FPGA `frame_rx` resets parser after **5 ms** mid-frame silence. On Windows PC, `uart_bridge.py` and `tools/record_wav.py` use `FrameParser(timeout_s=0.10)` because FTDI USB-UART batches packets on a 16 ms latency timer.
- **Frame `TYPE`s:**
  - `0x01 AUDIO_UP` (FPGA→PC): `flags` (1 B: bit0 speech, bit1 first frame, bit2 last frame) + 320 B PCM (160 samples = 10 ms).
  - `0x02 AUDIO_DOWN` (PC→FPGA): ≤ 1024 B PCM (512 B chunks default).
  - `0x03 TEXT` (PC→FPGA): 32 B ASCII (16 B line 1 + 16 B line 2).
  - `0x04 CTRL` (PC→FPGA): `cmd` (1 B) + `param` (2 B BE): `01 SET_STATE`, `02 BEEP`, `03 SHOW_MS`, `04 LCD_CLEAR`, `05 PLAY_END`.
  - `0x05 STATUS` (FPGA→PC, every 20 ms): `state(1), flags(1), fifo_free(2), sw(2), crc_err(1), overflow(1), underrun(1)`.
  - `0x06 EVENT` (FPGA→PC): `01 SPEECH_START`, `02 SPEECH_END`, `03 BTN`, `04 PLAY_START`, `05 PLAY_DONE`, `06 UNDERRUN`.
  - `0x7E PING` / `0x7F PONG`: Payload echo.
- **Speaker credit flow control:** PC sends a chunk only when `fifo_free - sent_since_status >= len(chunk) + 512`. FPGA starts playback when FIFO `>= 3200 B` (100 ms) or `PLAY_END` is received.

---

## 5. Verified FPGA Build & Simulation Metrics

Built with **Vivado 2025.2** (`scripts/build.tcl`, non-project mode) → `build/voicebridge_full.bit` (636,265 B):

| Metric | Result | Target |
| :--- | :---: | :---: |
| **WNS @ 100 MHz** | **`+0.565 ns`** | `≥ 0 ns` |
| **DRC / Bitstream Warnings** | **`0 Errors, 0 Warnings`** | `0` |
| **LUTs / Flip-Flops** | `1,699 (8.17%)` / `1,618 (3.89%)` | Minimal |
| **Latches / Async-Reset FFs** | **`0` / `0`** | `0` |
| **Block RAM** | `12 × RAMB36E1` (32 KB FIFO + 16 KB Ring) + `2 × RAMB18E1` | Inferred |
| **DSP48E1** | `1` (`vu_meter`) | — |
| **Vivado `xsim` Testbenches** | **5 / 5 PASS** (`tb_uart`, `tb_frame`, `tb_i2s_rx`, `tb_pcm_fifo`, `tb_vad_ring`) | All PASS |

### Rebuild Bitstream (only if RTL changes)
```powershell
C:\AMDDesignTools\2025.2\Vivado\bin\vivado.bat -mode batch -source scripts/build.tcl
```
Program `build/voicebridge_full.bit` via **Vivado Hardware Manager** (with `JP1 = JTAG`).

---

## 6. Quick Start (Windows PowerShell)

### 1) Install Python dependencies (Python 3.11+ / tested on 3.14.3)
```powershell
pip install pyserial numpy scipy fastapi uvicorn requests
```

### 2) Configure `.env`
Copy `.env.example` to `.env` and insert your free Gemini API key (never commit `.env`):
```powershell
Copy-Item .env.example .env
```
Set `MOCK_AI=1` in `.env` for 100% offline mock testing without internet.

### 3) Find the Basys 3 COM port
```powershell
python -c "import serial.tools.list_ports as lp; print('\n'.join(f'{p.device} | {p.description}' for p in lp.comports()))"
```
Look for `USB Serial Port (COMxx)` (e.g., `COM16` or `COM18`).

### 3b) Vietnamese voice (needed only for English → Vietnamese)
Windows: *Settings → Time & language → Speech → Add voices → Vietnamese*, then check both voices:
```powershell
python tools/check_voice.py
```

### 4) Run the system (2 parallel VS Code PowerShell terminals)
- **Terminal 1 (keep running):**
  ```powershell
  python server.py --port 8000
  ```
- **Terminal 2 (replace `COM16` with your port):**
  ```powershell
  python uart_bridge.py --port COM16 --baud 2000000 --server http://127.0.0.1:8000
  ```
- **Open Live Demo Dashboard:** `http://127.0.0.1:8000`

### 5) Hardware Bring-Up & Self-Test Tools
```powershell
python tools/selftest_uart.py --port COM16 --baud 2000000 ping
python tools/selftest_uart.py --port COM16 --baud 2000000 echo   # SW[15:12]=0001 (Mode 1)
python tools/selftest_uart.py --port COM16 --baud 2000000 crc
python tools/selftest_uart.py --port COM16 --baud 2000000 text --line1 "Hello" --line2 "Basys 3"
python tools/record_wav.py --port COM16 --baud 2000000 --seconds 5 --out test.wav   # Mode 4
python tools/play_wav.py   --port COM16 --baud 2000000 --gen-test-tone              # Mode 5
```

---

## 7. Repository Structure

```text
VoiceBridge/
├── rtl/                         # 24 Verilog-2001 RTL modules (< 300 lines each)
│   ├── top.v                    # Top-level (8 modes via SW[15:12])
│   ├── audio_subsystem.v        # I2S RX/TX, DC-blocker, gain, VU, VAD, ring, FIFO, speaker
│   ├── proto_handler.v          # Bidirectional frame handler, Mode 0 FSM, STATUS/EVENT/CTRL
│   ├── i2s_clkgen.v, i2s_rx.v, i2s_tx.v
│   ├── dc_blocker.v, gain_sat.v, vu_meter.v, sine_gen.v
│   ├── energy_vad.v, mic_ring_uplink.v    # Energy VAD + 16 KB BRAM (300 ms pre-roll)
│   ├── pcm_fifo.v, spk_player.v           # 32 KB BRAM speaker FIFO + playback FSM
│   ├── uart_rx.v, uart_tx.v, crc8.v, frame_rx.v, frame_tx.v
│   └── i2c_master.v, lcd1602.v, seg7.v, sync_2ff.v, debounce.v
├── constr/basys3.xdc            # 61 Basys 3 pins (LVCMOS33, PULLUP on lcd_sda)
├── scripts/build.tcl            # Non-project Vivado batch build + timing/util/DRC reports
├── tb/                          # 5 Vivado xsim testbenches (uart, frame, i2s_rx, pcm_fifo, vad_ring)
├── tools/                       # selftest_uart.py, record_wav.py, play_wav.py
├── services/
│   ├── real_ai.py               # normalize_mic_pcm + Gemini 2.5 Flash + warm Windows SAPI5 TTS
│   ├── mock_ai.py               # Offline mock STT/MT/TTS (MOCK_AI=1)
│   └── dashboard_state.py       # Thread-safe DashboardStore + non-blocking TelemetryClient
├── static/dashboard.html        # Standalone dark-mode Live Demo Dashboard (zero CDN)
├── server.py                    # FastAPI 127.0.0.1:8000 (auto-loads .env)
├── uart_bridge.py               # UART <-> FastAPI bridge, 2 s/line LCD scroll, telemetry
├── .env.example                 # Template for local .env (real .env is gitignored)
├── .gitignore                   # Ignores .env, build/, *.wav, Vivado logs/dumps
├── HANDOFF.md                   # Detailed live status, solved bugs & prioritized Next Steps
└── README.md                    # This file
```

---

## 8. Rules & Guardrails for AI Agents / Contributors

1. **Read [`HANDOFF.md`](HANDOFF.md) first** before making changes — it lists the exact current pending tasks (e.g., fixing `ovf = 255` in `CreditController`, adding Tier-2 `scipy.signal` noise filtering + `trim_silence`, HTTP Keep-Alive, echo cooldown, and 5-sentence avg latency on the Dashboard).
2. **Do NOT modify or rebuild FPGA RTL** unless there is a verified hardware bug (`build/voicebridge_full.bit` is already verified on hardware at `WNS = +0.565 ns`). If RTL must change: keep pure Verilog-2001, 0 IP, 0 CPU, single 100 MHz clock, synchronous reset, `LVCMOS33` pins unchanged, `< 300` lines/file, re-run all 5 `xsim` testbenches, and verify `WNS ≥ 0`.
3. **Keep every code file `< 300` lines.**
4. **Never hardcode API keys** in source files, never commit `.env`, and never switch to paid / credit-card-required APIs.
5. **Windows PowerShell 5.1:** chain commands with `; if ($LASTEXITCODE -ne 0) { exit 1 }` instead of `&&`; keep `ser.set_buffer_size(rx_size=65536, tx_size=65536)` and PC-side `FrameParser(timeout_s=0.10)`.
6. **Known solved pitfalls (do not regress):**
   - `gemini-4-hydrogen` on `/v1beta/interactions` frequently returns `503` → default stays `gemini-2.5-flash` (`generateContent`, `thinkingBudget: 0`).
   - Cold-spawning `powershell.exe` per SAPI5 utterance costs ~750 ms → keep `_WarmSapiTTS` (~13–32 ms).
   - `FrameParser(timeout_s=0.005)` drops split `AUDIO_UP` frames on Windows FTDI → keep `timeout_s=0.10` on PC.
