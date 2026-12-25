# HANDOFF — VoiceBridge Chip Challenge 2026 (Chặng 1)

> Cập nhật: `2026-12-25` | Trạng thái: **Đã chạy trọn vòng trên phần cứng thật (Basys 3 + Mic + Loa + LCD + Live Dashboard)**.

---

## 1. Mục tiêu & Phạm vi hiện tại (Scope)
- **Mục tiêu:** Thiết bị dịch giọng nói **Việt → Anh thời gian thực** (hỗ trợ nhận diện giọng 3 miền Bắc/Trung/Nam và tiếng dân tộc phổ biến tại Việt Nam) chạy trên FPGA Basys 3 + PC backend.
- **Phạm vi đã chốt:** Chỉ làm **Chặng 1**, bỏ qua Chặng 2 (để lại >90% tài nguyên FPGA dự phòng mở rộng).
- **Bảng chấm điểm Vòng 1 (100đ + 5đ cộng):**

| Tiêu chí | Điểm | Yêu cầu cốt lõi |
| :--- | :---: | :--- |
| Sản phẩm chạy được | 30 | Đủ đầu vào/đầu ra, không treo khi demo |
| Độ chính xác | 20 | 5 câu × 4đ, dịch đúng ý |
| Tốc độ phản hồi | 10 | TB 5 câu (nói xong → loa phát): **≤ 3s = 10đ**, 3–5s = 6đ, 5–8s = 3đ, >8s = 0đ |
| Phần cứng & hoàn thiện | 15 | Dây gọn, màn hình dễ đọc, âm thanh rõ, hộp (không bắt buộc) |
| Sáng tạo | 10 | Ý tưởng ứng dụng, tính năng thêm |
| Trình bày & trả lời | 15 | Mọi thành viên giải thích được phần mình làm |
| Điểm cộng | +5 | Tự phát hiện giọng nói (không bấm nút) + lọc nhiễu |

- **Ràng buộc cứng:**
  - Phần cứng: Digilent Basys 3 (`xc7a35tcpg236-1`), clock `100 MHz`.
  - RTL: **100% Verilog-2001 thuần**, không IP Vivado, không MicroBlaze/CPU, FIFO/ring tự suy luận BRAM từ mảng `reg`.
  - AI/Cloud: **Không dùng API cần thẻ thanh toán** (Gemini API key miễn phí qua `.env` + Windows SAPI5 TTS cục bộ + fallback offline `MOCK_AI=1`).
  - Quy ước mã nguồn: Mọi file code `< 300` dòng.

---

## 2. Kiến trúc & Tech Stack đã chốt

### 2.1. Phần cứng (FPGA / Vivado)
- **Công cụ:** Vivado `2025.2` tại `C:\AMDDesignTools\2025.2\Vivado\bin\vivado.bat` (chưa có trong `PATH`).
- **Build:** Non-project batch qua `scripts/build.tcl` → xuất `build/voicebridge_full.bit`.
- **Clock/Reset:** 1 miền clock duy nhất `100 MHz` (`W5`), reset đồng bộ (`por_rst | btnL`), dùng clock-enable cho mọi nhịp chậm.
- **Định dạng âm thanh:** PCM 16-bit signed, mono, little-endian; `BCLK = 100M/98 ≈ 1.0204 MHz`, `LRCLK = BCLK/64 ≈ 15.944 kHz`.
- **Jumper bắt buộc khi nạp JTAG:** `JP1 = JTAG`.

| Ngoại vi | Thông số / Giao thức | Chân Basys 3 (`LVCMOS33`) | Ghi chú quan trọng |
| :--- | :--- | :--- | :--- |
| **Mic INMP441** | I2S Philips 24-bit MSB-first (`MIC_SLOT=0`, `I2S_DELAY=1`) | `JA1(J1)=SCK`, `JA2(L2)=WS`, `JA3(J2)=SD`, `JA5=GND`, `JA6=3.3V` | **`L/R` bắt buộc nối `GND`** (trống/3.3V sẽ thu toàn `0`) |
| **Loa MAX98357A** | I2S Philips 16-bit dual-slot (chung BCLK/LRCLK) | `JB1(A14)=BCLK`, `JB2(A16)=LRC`, `JB3(B15)=DIN`, `JB4(B16)=SD_MODE`, `JB5=GND`, `JB6=3.3V` | `SD_MODE` mức cao = bật amp |
| **LCD1602 (PCF8574)** | I2C `100 kHz`, `LCD_ADDR=7'h27`, write-only ignore ACK | `JC1(K17)=SCL`, `JC2(M18)=SDA` (`PULLUP true`), `JC5=GND`, `JC6=3.3V` | Hot-plug lỗi chữ → bấm `BTNL` re-init |
| **USB-UART** | 8N1, **2,000,000 baud** (`CLKS_PER_BIT=50`) | `RsRx=B18`, `RsTx=A18` | Cổng gần nhất: **`COM18`** (`SER=210183C09F67B`; board cũ: `COM16`) |

- **Công tắc chuẩn Mode 0 (tự động nhận giọng, trái → phải `SW15..SW0`):**
  - **Gạt LÊN (`1`):** chỉ **`SW2`** (`SW[3:2]=01`, gain mic ×2) và **`SW0`** (`SW[1:0]=01`, ngưỡng VAD = `350`).
  - **Gạt XUỐNG (`0`):** tất cả 14 công tắc còn lại (`SW[15:12]=0000` Mode 0, `SW[4]=0` Auto VAD).
  - *Bản đồ mode `SW[15:12]`*: `0` VoiceBridge full, `1` UART echo, `2` sin 440 Hz, `3` VU meter, `4` Mic→WAV, `5` WAV→Loa, `6` LCD test, `7` Mic→Loa -12 dB.
  - *Nút nhấn*: `BTNU/BTND` chỉnh âm lượng loa (`vol_atten` 0..5), `BTNL` reset + re-init LCD, `BTNR` xóa lỗi/thoát `SHOW_MS`, `BTNC` PTT (chỉ dùng khi `SW4=1`).

### 2.2. Phần mềm (PC Backend)
- **Môi trường:** Windows, Python `3.14.3` global (không dùng `.venv`).
- **Thư viện:** `pyserial`, `numpy`, `scipy`, `fastapi`, `uvicorn`, `requests`.
- **Stack AI:**
  - **STT + Translate (1 lượt):** Gemini REST API (`gemini-2.5-flash`, `generateContent`, `thinkingBudget: 0`, `temperature: 0.0`, JSON `{"vi","en","lang"}`, có fallback 503 sẵn cho `interactions`).
  - **TTS:** Windows SAPI5 (`System.Speech`) giữ tiến trình PowerShell chạy nóng (`_WarmSapiTTS`, ~13–32 ms/câu), xuất PCM 16 kHz mono int16 LE.
  - **Offline fallback:** `MOCK_AI=1` trong `.env`.
- **Giao thức khung UART 2 chiều (`2 Mbps`):**
  - Khung: `A5 5A | TYPE | SEQ | LEN_H LEN_L | PAYLOAD (0..1024 B) | CRC8` (poly `0x07`, init `0x00`, tính trên `TYPE..PAYLOAD`).
  - `TYPE`: `0x01 AUDIO_UP` (1 B flags + 320 B PCM), `0x02 AUDIO_DOWN` (≤1024 B PCM), `0x03 TEXT` (32 B ASCII), `0x04 CTRL` (`01 SET_STATE`, `02 BEEP`, `03 SHOW_MS`, `04 LCD_CLEAR`, `05 PLAY_END`), `0x05 STATUS` (20 ms: state, flags, `fifo_free` 2 B, `SW` 2 B, `crc_err`, `overflow`, `underrun`), `0x06 EVENT` (`01 SPEECH_START`, `02 SPEECH_END`, `03 BTN`, `04 PLAY_START`, `05 PLAY_DONE`, `06 UNDERRUN`), `0x7E PING`, `0x7F PONG`.
  - Điều tốc phát loa (credit): `fifo_free - sent >= chunk + 512`; FPGA bắt đầu phát khi FIFO `>= 3200 B` hoặc nhận `PLAY_END`.
- **Live Demo Dashboard:** `http://127.0.0.1:8000` (polling `GET /api/state` mỗi `250 ms`, telemetry đẩy nền bằng daemon thread không chặn UART).

---

## 3. Những việc ĐÃ XONG (Verified)
- **FPGA RTL & Synthesis/Implementation:**
  - Hoàn thiện 24 module Verilog-2001 (`< 300` dòng/file), **5/5 testbench `xsim` PASS** (`tb_uart`, `tb_frame`, `tb_i2s_rx`, `tb_pcm_fifo`, `tb_vad_ring`).
  - Bitstream `build/voicebridge_full.bit` (`636,265 B`): **`WNS = +0.565 ns` @ 100 MHz**, `0` DRC Errors/Warnings, `1699 LUT (8.17%)`, `1618 FF (3.89%)`, `0 Latch`, `12×RAMB36E1 + 2×RAMB18E1`, `1×DSP48E1`.
  - **Đã nạp & chạy thực tế** trên board Basys 3 (Mode 0 tự động, mic INMP441, loa MAX98357A, LCD1602, UART 2 Mbps).
- **PC Backend & Tools:**
  - `uart_bridge.py` (`291` dòng): nâng timeout parser `0.005 → 0.10 s` cho Windows FTDI 16 ms latency timer; bỏ qua câu `< 6400 B` (200 ms); in log chẩn đoán `frames/drop/to/crc/Peak/RMS dBFS`; lưu câu gần nhất `build/last_utt.wav`; **LCD cuộn dọc bản dịch tiếng Anh mỗi `2s/dòng` (non-blocking)**; đẩy telemetry sang Dashboard.
  - `tools/record_wav.py` (`109` dòng): đã tăng timeout parser `0.10 s`.
  - `services/real_ai.py` (`276` dòng): `normalize_mic_pcm()` (khử DC dư, bỏ im lặng `peak < 30`, auto-gain cap `×16`); prompt siết chống bịa từ + nhận diện phương ngữ **3 miền Bắc/Trung/Nam & tiếng dân tộc** trả nhãn `lang`; warm SAPI5 TTS worker.
  - `services/dashboard_state.py` (`124` dòng), `static/dashboard.html` (`226` dòng), `server.py` (`136` dòng): Live Dashboard dark-mode thuần HTML/CSS/JS, endpoint `/`, `/health`, `/api/state`, `/api/telemetry`, `/api/clear`, `/translate`.
- **Kết quả đo kiểm thực tế (FastAPI `TestClient` + live Gemini):**
  - `GET /`: `200 OK` (`11,856` ký tự HTML).
  - `GET /health`: `{'status': 'ok', 'mock_ai': '0', 'engine': 'gemini(gemini-2.5-flash)+sapi5'}`.
  - Live `POST /translate` (`"Xin chao"`): `lang='Tiếng Việt'`, `vi_raw='xin chào'`, `en_text='hello'`, `stt_ms=1806.1 ms`, `tts_ms=13.3 ms`, `total_ms=1819.4 ms`, `pcm_bytes=40960`.
  - Telemetry & clear: `POST /api/telemetry` → `GET /api/state` (`connected=True`, `crc_err=0`); `POST /api/clear` xóa sạch lịch sử.
  - Parser split test: `FrameParser(0.10)` giữ nguyên khung `AUDIO_UP` khi bị tách `20 ms` giữa khung (`timeout=0`).

---

## 4. Những việc ĐANG DỞ / LỖI TỒN ĐỌNG (Blockers & Bugs)
- **Blocker nghiêm trọng:** **Không có** — hệ thống đã demo trọn vòng được.
- **Tồn đọng kỹ thuật cần xử lý (để tối ưu điểm chấm):**
  - *Lọc nhiễu tầng 2 chưa làm:* Mới có `dc_blocker.v` (khử DC) trên FPGA; chưa có bộ lọc thông dải/giảm nhiễu phổ phía PC để bảo đảm trọn `+5đ` điểm cộng ("lọc nhiễu") khi demo nơi ồn.
  - *Tối ưu latency còn dư địa:* Độ trễ thực tế hiện khoảng `1.6–2.4s` (`500 ms` VAD silence + `1.0–1.8s` Gemini + `~100 ms` FIFO pre-buffer). Chưa cắt khoảng lặng thừa (`trim_silence`) trước khi gửi Gemini và `uart_bridge.py` chưa dùng `requests.Session()` keep-alive.
  - *Chưa hiển thị `TB 5 câu` trên Dashboard* (đúng luật chấm *"lấy trung bình 5 câu"*).
  - *Chưa có chống echo cooldown* sau `PLAY_DONE` nếu đặt loa gần mic.
- **Lỗi/cách đã thử nhưng KHÔNG dùng lại (tránh lặp):**
  - `gemini-4-hydrogen` qua `/v1beta/interactions`: thường trả `503` quá tải → đã chuyển mặc định sang `gemini-2.5-flash` (`generateContent`, `thinkingBudget: 0`).
  - Gọi `powershell.exe` lạnh mỗi câu cho SAPI5: tốn `~750 ms` → đã thay bằng `_WarmSapiTTS` chạy nóng (`~13–32 ms`).
  - `FrameParser(timeout_s=0.005)` phía PC: bị Windows FTDI latency timer `16 ms` cắt rớt khung `AUDIO_UP` → đã tăng `0.10 s`.
  - Lỗi phần cứng từng gặp: chân `L/R` mic INMP441 không nối `GND` → `build/last_utt.wav` toàn `0`; hot-plug LCD → hiện ký tự lạ (fix bằng bấm `BTNL`).
- **Bảo mật & vệ sinh repo:**
  - `GEMINI_API_KEY` cũ từng được dán vào chat ở phiên trước → **cần thu hồi & tạo key mới sau demo**.
  - File rác tạm ở thư mục gốc (`vivado.log`, `vivado.jou`, `hs_err_pid20328.*`, `build/sim/`) chưa dọn.

---

## 5. Cấu trúc thư mục & File quan trọng

```text
VoiceChip_1stprize/
├── rtl/                     # 24 module Verilog-2001 (< 300 dòng/file)
│   ├── top.v                # Top-level Basys 3 (8 mode SW[15:12])
│   ├── audio_subsystem.v    # Ghép I2S, DC-blocker, gain, VU, VAD, ring, FIFO, loa
│   ├── proto_handler.v      # Giao thức UART 2 chiều, FSM Mode 0, CTRL/STATUS/EVENT
│   ├── i2s_clkgen.v, i2s_rx.v, i2s_tx.v
│   ├── dc_blocker.v, gain_sat.v, vu_meter.v, sine_gen.v
│   ├── energy_vad.v, mic_ring_uplink.v    # VAD + pre-roll/uplink 16 KB BRAM
│   ├── pcm_fifo.v, spk_player.v           # FIFO loa 32 KB BRAM + credit
│   ├── uart_rx.v, uart_tx.v, crc8.v, frame_rx.v, frame_tx.v
│   └── i2c_master.v, lcd1602.v, seg7.v, sync_2ff.v, debounce.v
├── constr/basys3.xdc        # 61 chân Basys 3 (LVCMOS33, PULLUP SDA)
├── scripts/build.tcl        # Build non-project Vivado -> build/voicebridge_full.bit
├── tb/                      # 5 testbench xsim (tb_uart, tb_frame, tb_i2s_rx, tb_pcm_fifo, tb_vad_ring)
├── tools/
│   ├── selftest_uart.py     # Self-test ping/echo 1MB/crc/text + FrameParser/CRC8
│   ├── record_wav.py        # Thu Mode 4 -> WAV 16 kHz (timeout 0.10 s)
│   └── play_wav.py          # Phát WAV qua Mode 5 có CreditController
├── services/
│   ├── real_ai.py           # Gemini 2.5 Flash (3 miền + dân tộc) + _WarmSapiTTS + normalize
│   ├── mock_ai.py           # Fallback offline khi MOCK_AI=1
│   └── dashboard_state.py   # DashboardStore + TelemetryClient nền
├── static/dashboard.html    # Live Demo Dashboard (thuần HTML/CSS/JS, 0 CDN)
├── server.py                # FastAPI 127.0.0.1:8000 (auto-load .env)
├── uart_bridge.py           # Cầu nối UART <-> FastAPI, cuộn LCD 2s/dòng, telemetry
├── build/voicebridge_full.bit # Bitstream đã build & kiểm chứng (WNS +0.565 ns)
├── .env                     # Chỉ chứa biến: GEMINI_API_KEY, GEMINI_MODEL, GEMINI_API_MODE, MOCK_AI (KHÔNG COMMIT)
├── .gitignore               # Đã ignore .env, build/, *.wav, v.v.
└── HANDOFF.md               # Tài liệu bàn giao này
```

---

## 6. Việc cần làm NGAY ở phiên tiếp theo (Next Steps)

1. **Thêm lọc nhiễu tầng 2 + `trim_silence` trong `services/real_ai.py`** *(ưu tiên cao nhất — ăn trọn +5đ & tăng tốc độ/độ chính xác)*
   - Lọc thông dải `scipy.signal` Butterworth `120–7200 Hz` + spectral subtraction nhẹ ước lượng ồn nền từ đoạn đầu `300 ms` pre-roll + cắt khoảng lặng dư đầu/cuối (chỉ giữ ~`80 ms` đệm).
   - *Verification:* Chạy test trên audio nhiễu giả lập và `build/last_utt.wav` → SNR tăng rõ, dung lượng WAV gửi Gemini giảm `≥ 25%`, `/translate` trả đúng câu và `stt_ms` giảm.
2. **Tối ưu HTTP Keep-Alive, chống echo & hiển thị `TB 5 câu` trên Dashboard**
   - Đổi `requests.post` sang `requests.Session()` + thêm echo cooldown `250 ms` sau `PLAY_DONE` trong `uart_bridge.py` (giữ `< 300` dòng).
   - Tính và hiển thị `TB 5 câu gần nhất (ms)` trong `services/dashboard_state.py` & `static/dashboard.html`.
   - *Verification:* Nói 5 câu liên tiếp trên board thật → `TB 5 câu ≤ 3000 ms`, không tự kích lặp sau `PLAY_DONE`, kiểm tra mọi file `< 300` dòng.
3. **(Tùy chọn điểm sáng tạo) Dịch 2 chiều Việt ↔ Anh bằng công tắc `SW5`**
   - Đọc bit 5 của `STATUS.sw` phía PC (không sửa FPGA): `SW5=0` giữ Việt→Anh, `SW5=1` tự động Việt↔Anh.
   - *Verification:* Gạt `SW5=1` nói tiếng Anh → dịch sang tiếng Việt hiện lên Dashboard; `SW5=0` giữ nguyên Việt→Anh.
4. **Chuẩn bị tài liệu Q&A cho cả nhóm + dọn file rác & xoay vòng API key sau demo**
   - Tóm tắt phân vai & 10 câu hỏi giám khảo hay hỏi (I2S, DC-blocker, VAD/pre-roll 16 KB, FIFO credit 32 KB, CRC8, timing `WNS +0.565 ns`, lọc nhiễu).
   - Dọn `vivado.log`, `vivado.jou`, `hs_err_pid20328.*`, `build/sim/`; tạo lại `GEMINI_API_KEY` mới sau buổi thi.
   - *Verification:* `.env` không bị track git, không còn file log rác, mỗi thành viên trình bày trôi chảy phần mình phụ trách.

---

## 7. Quy tắc cứng cho Agent phiên sau
- **Không sửa/build lại FPGA** trừ khi có lỗi phần cứng thực sự (`build/voicebridge_full.bit` đã verified `WNS = +0.565 ns`). Nếu bắt buộc sửa RTL: Verilog-2001 thuần, 0 IP, 0 CPU, 1 clock `100 MHz`, reset đồng bộ, không latch, không `#delay`, giữ nguyên bảng ghim chân **`LVCMOS33` (3.3V cho mọi Pmod)**, mỗi file `< 300` dòng, chạy lại đủ 5 testbench `xsim` và đạt `WNS ≥ 0`.
- **Không đổi sang API trả phí / yêu cầu thẻ thanh toán.** Tuyệt đối không hardcode API key trong mã nguồn, không in key ra log, không commit `.env`.
- **Môi trường Windows PowerShell 5.1:**
  - Dùng `; if ($LASTEXITCODE -ne 0) { exit 1 }` thay vì `&&`.
  - Gọi Vivado qua đường dẫn đầy đủ `C:\AMDDesignTools\2025.2\Vivado\bin\vivado.bat`.
  - `pyserial` luôn gọi `set_buffer_size(rx_size=65536, tx_size=65536)` và dùng `FrameParser(timeout_s=0.10)`.
- **Lệnh chạy hệ thống thực tế (mở 2 tab Terminal VS Code song song):**
  - Tab 1 (giữ chạy nền): `python server.py --port 8000`
  - Tab 2 (kiểm tra lại số cổng COM nếu đổi USB): `python uart_bridge.py --port COM18 --baud 2000000 --server http://127.0.0.1:8000`
  - Mở Dashboard: `http://127.0.0.1:8000`
