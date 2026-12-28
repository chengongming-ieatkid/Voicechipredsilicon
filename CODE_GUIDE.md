# CODE GUIDE — Danh sách file cần đọc & giải thích (VoiceBridge 2026 — V3 + Dịch 2 chiều)

> Cập nhật: `2026-12-28` | Áp dụng cho: **FPGA Basys 3 V3 (`bitstream/voicebridge_test_v3.bit`) + PC Backend dịch 2 chiều tự động (`Việt ↔ Anh`)**
> Mục tiêu: Giúp cả nhóm nắm trọn kiến trúc nhanh nhất, chia rõ 3 mảng để trả lời trôi chảy mọi câu hỏi của Ban giám khảo.

---

## 1. Sơ đồ luồng dữ liệu tổng thể (End-to-End)

```mermaid
flowchart LR
    MIC["Mic INMP441 (I2S 24-bit)"] --> I2SRX["i2s_rx"]
    I2SRX --> DC["dc_blocker"]
    DC --> HP["hp_filter (x2, V3)"]
    HP --> GAIN["gain_sat (SW3:2)"]
    GAIN --> VAD["adaptive_vad (V3, cho im 800ms)"]
    GAIN --> RING["mic_ring_uplink (16KB, pre-roll 300ms)"]
    VAD --> RING
    RING --> UTX["frame_tx + uart_tx (2 Mbps)"]
    UTX --> BRIDGE["uart_bridge.py + early_translate.py (gui som 300ms)"]
    BRIDGE --> SRV["server.py (FastAPI 127.0.0.1:8000)"]
    SRV --> AI["real_ai.py (Gemini 2-way, 1 request)"]
    AI -- "VI -> EN" --> SAPI["Windows SAPI5 nong (~10-20 ms)"]
    AI -- "EN -> VI" --> VTTS["vi_tts.py (Google TTS + PyAV)"]
    SAPI --> BRIDGE
    VTTS --> BRIDGE
    BRIDGE --> DASH["Dashboard (en_text co dau)"]
    BRIDGE --> URX["uart_rx + frame_rx"]
    URX --> PROTO["proto_handler.v (FSM + STATUS 20ms)"]
    PROTO --> LCD["lcd1602.v + i2c_master.v (ASCII)"]
    PROTO --> FIFO["pcm_fifo.v (32KB BRAM)"]
    FIFO --> PLAY["spk_player.v + i2s_tx"]
    PLAY --> SPK["Loa MAX98357A"]
```

---

## 2. Quy ước mức độ ưu tiên đọc

| Mức | Ý nghĩa | Thời gian gợi ý |
| :---: | :--- | :--- |
| **P0** | **Cốt lõi bắt buộc** — nắm trọn luồng chính, mọi thành viên đều phải hiểu tổng quan | ~45–60 phút |
| **P1** | **Đọc sâu theo mảng phụ trách** — dùng khi giám khảo hỏi xoáy phần cứng/giao thức/UI | ~30 phút/mảng |
| **P2** | **Kiểm chứng & số liệu dẫn chứng** — đọc để nhớ kết quả testbench & benchmark model | ~15 phút |

---

## 3. Chi tiết từng file cần đọc & giải thích

### Nhóm 0 — Tài liệu tổng quan (cả nhóm đọc đầu tiên)

| Ưu tiên | File | Giải thích |
| :---: | :--- | :--- |
| **P0** | `HANDOFF.md` | Bức tranh tổng thể dự án: bảng chấm điểm, sơ đồ chân Basys 3 (`LVCMOS33`), quy ước công tắc `SW`, giao thức khung UART, tài nguyên FPGA (`WNS`). |
| **P0** | `HANDOFF_2WAY.md` | Tài liệu chi tiết phần dịch 2 chiều tự động (`Việt ↔ Anh`): kiến trúc, hợp đồng dữ liệu JSON, lỗi thực tế đã xử lý và benchmark 7 model Gemini. |

---

### Nhóm 1 — FPGA: Âm thanh, Lọc nhiễu & VAD V3

*Đọc theo đúng thứ tự tín hiệu đi từ Mic vào → qua lọc/VAD/đệm → và đường phát ra Loa.*

| Ưu tiên | File | Số dòng | Vai trò & điểm kỹ thuật cốt lõi cần nắm |
| :---: | :--- | :---: | :--- |
| **P0** | `rtl/top.v` | `235` | **Khối tổng trên Basys 3:** 1 miền clock duy nhất `100 MHz`, reset đồng bộ (`por_rst \| btnL`), đồng bộ 2-FF cho 16 công tắc, debounce 5 nút nhấn, chọn 8 mode bằng `SW[15:12]` (Mode `0` = VoiceBridge full). |
| **P0** | `rtl/audio_subsystem.v` | `243` | **Xương sống phân hệ âm thanh:** nối chuỗi thu `i2s_rx → dc_blocker → hp_filter → gain_sat → adaptive_vad → mic_ring_uplink` (khi `VAD_V2=1`) và đường phát `pcm_fifo → spk_player → i2s_tx`. Có **`guard_cnt` 300 ms** tự tắt mic và ghi im lặng vào vòng đệm sau khi loa ngừng phát để **chống vọng (echo)**. Nút `BTNU`/`BTND` chỉnh âm lượng loa (`vol_atten` 0..5). |
| **P0** | `rtl/adaptive_vad.v` | `152` | **Trọng tâm bản V3:** tự ước lượng nền ồn `noise_floor` bằng giá trị nhỏ nhất của 5 khối × 64 khung (~2.6–3.2 s). Dùng ngưỡng bật/tắt có trễ (**hysteresis**) theo `SW[1:0]` để không cắt cụt đuôi câu. Chờ im **`800 ms`** (`SILENCE_FRAMES=80`), bỏ qua tiếng động ngắn **`≤ 30 ms`** (`BLIP_FRAMES=3`), tự cắt ở `12 s` (`MAX_FRAMES=1200`), và hỗ trợ **giữ để nói PTT** (`SW4=1 + BTNC`). |
| **P0** | `rtl/hp_filter.v` | `54` | **Bộ lọc thông cao bậc 2** (2 tầng 1 cực nối tiếp: `y = x - x1 + y1 - (y1 >>> SHIFT)`). Khử ù điện 50/100 Hz và tiếng rầm tần số thấp **không tốn DSP** (chỉ dùng phép cộng và dịch bit). |
| **P0** | `rtl/mic_ring_uplink.v` | `165` | **Vòng đệm mic `16 KB` BRAM** (50 khung × 320 B). Vừa làm bộ đệm **pre-roll 30 khung (`300 ms`)** để không bao giờ mất âm tiết đầu câu khi Auto VAD kích hoạt, vừa làm hàng đợi gửi khung `AUDIO_UP` lên PC kèm `flags` đánh dấu khung đầu/cuối câu. |
| **P0** | `rtl/pcm_fifo.v` | `95` | **FIFO loa đồng bộ `32 KB`** (`AW=15`), viết thuần mảng `reg` đọc đồng bộ để Vivado tự suy luận BRAM (**0 IP Vivado**). Xuất `free_bytes` phục vụ điều tốc credit chống tràn/đứt tiếng. |
| **P1** | `rtl/dc_blocker.v` | `59` | Khử thành phần một chiều (DC offset) từ tín hiệu 24-bit của mic INMP441 (`y[n] = x[n] - x[n-1] + y[n-1] - (y[n-1] >>> 8)`) và cắt bão hòa xuống 16-bit signed. |
| **P1** | `rtl/spk_player.v` | `146` | Đọc 2 byte little-endian từ `pcm_fifo` phát sang `i2s_tx`. Chỉ bắt đầu phát khi FIFO có **`≥ 3200 B` (100 ms pre-buffer)** hoặc nhận lệnh `PLAY_END`; tự phát sinh sự kiện `PLAY_START`, `PLAY_DONE`, `UNDERRUN`. |
| **P1** | `rtl/i2s_clkgen.v` | `69` | Chia clock từ `100 MHz` bằng **clock-enable** sinh chung `BCLK ≈ 1.0204 MHz` và `LRCLK ≈ 15.944 kHz` cho cả mic và loa (đảm bảo toàn thiết kế chỉ có 1 miền clock duy nhất). |
| **P1** | `rtl/i2s_rx.v` | `67` | Thu I2S chuẩn Philips 24-bit MSB-first từ mic INMP441 (lấy mẫu `SD` đã đồng bộ 2-FF tại cạnh lên `BCLK`; lưu ý chân `L/R` mic bắt buộc nối `GND`). |
| **P1** | `rtl/i2s_tx.v` | `59` | Phát mẫu PCM 16-bit ra loa MAX98357A theo chuẩn I2S Philips, xuất cùng 1 mẫu ra cả 2 slot trái/phải. |
| **P1** | `constr/basys3.xdc` | `93` | Ràng buộc chân Basys 3 (mọi chân đều `LVCMOS33` 3.3V, bật `PULLUP` cho chân I2C `SDA`). |
| **P1** | `scripts/build_test_v3.tcl` | `82` | Script Vivado non-project bật tham số **`VAD_V2=1`** để tổng hợp và xuất `bitstream/voicebridge_test_v3.bit`. |

---

### Nhóm 2 — FPGA: Giao thức UART 2 Mbps, FSM & Hiển thị

| Ưu tiên | File | Số dòng | Vai trò & điểm kỹ thuật cốt lõi cần nắm |
| :---: | :--- | :---: | :--- |
| **P0** | `rtl/proto_handler.v` | `282` | **Trái tim điều khiển giao thức 2 chiều:** quản lý FSM trạng thái (`IDLE → LISTEN → THINK → SPEAK / ERROR`), giải mã lệnh `PING→PONG`, `TEXT` (LCD), `CTRL` (`SET_STATE`, `BEEP`, `SHOW_MS`, `LCD_CLEAR`, `PLAY_END`), ghi `AUDIO_DOWN` vào FIFO loa. Định kỳ **`20 ms`** gửi gói `STATUS` (báo `fifo_free`, `SW`, bộ đếm lỗi `crc_err/overflow/underrun`) và gửi `EVENT` khi có sự kiện VAD/loa. |
| **P0** | `rtl/frame_rx.v` | `223` | Bộ tách khung UART `A5 5A \| TYPE \| SEQ \| LEN_H LEN_L \| PAYLOAD (0..1024 B) \| CRC8`. Có **bộ đệm kép BRAM `2×1024 B`**, kiểm tra độ dài, CRC8 và tự đồng bộ lại khi lỗi/timeout. |
| **P0** | `rtl/frame_tx.v` | `232` | Bộ đóng gói khung UART tương ứng, tự động tính CRC8 trên `TYPE..PAYLOAD` khi đẩy byte ra `uart_tx`. |
| **P0** | `rtl/crc8.v` | `57` | Tính **CRC-8/SMBUS** (đa thức `0x07`, init `0x00`, MSB trước), xử lý 1 byte mỗi chu kỳ clock để phát hiện hỏng dữ liệu trên đường truyền 2 Mbps. |
| **P1** | `rtl/uart_rx.v` | `133` | Bộ thu UART 8N1 (`2,000,000 baud`, `CLKS_PER_BIT=50`), đồng bộ 2-FF chân RX, lấy mẫu giữa bit và về `IDLE` ngay giữa stop bit để chịu sai lệch baud. |
| **P1** | `rtl/uart_tx.v` | `107` | Bộ phát UART 8N1 bằng bộ đếm chu kỳ trên miền clock `100 MHz`. |
| **P1** | `rtl/lcd1602.v` | `296` | Khởi tạo và ghi chuỗi 2×16 ký tự ASCII ra LCD1602 chế độ 4-bit thông qua module I2C PCF8574 (`P0=RS, P1=RW, P2=EN, P3=BL, P4..P7=D4..D7`). |
| **P1** | `rtl/i2c_master.v` | `176` | Master I2C `100 kHz` chỉ ghi (**write-only, bỏ qua ACK**) để rút/cắm nóng LCD không bao giờ làm treo FSM. |
| **P1** | `rtl/seg7.v` | `152` | Quét 4 LED 7 đoạn trên Basys 3: hiện lỗi dạng HEX (`{crc_err, underrun}`) hoặc độ trễ ms thập phân (`0..9999`) bằng thuật toán Double Dabble. |

---

### Nhóm 3 — PC Backend, Dịch sớm, AI 2 chiều & Dashboard

| Ưu tiên | File | Số dòng | Vai trò & điểm kỹ thuật cốt lõi cần nắm |
| :---: | :--- | :---: | :--- |
| **P0** | `uart_bridge.py` | `299` | **Cầu nối UART ↔ FastAPI:** ghép khung `AUDIO_UP` (`FrameParser` timeout `0.10 s` cho Windows FTDI 16 ms), tích hợp `EarlyTranslator`, cuộn LCD `2s/dòng` bằng `lcd_text` (ASCII sạch), bơm âm thanh `AUDIO_DOWN` theo **`CreditController`** (chỉ gửi khi `fifo_free` còn dư), đo độ trễ E2E từ mốc nói xong thật và đẩy telemetry nền. |
| **P0** | `services/early_translate.py` | `116` | **Bí quyết tốc độ bản V3:** `SpeechTail` lọc thông cao `160 Hz` phía PC; khi thấy người nói im **`300 ms`**, gửi dịch sớm song song trong lúc FPGA còn chờ đủ **`800 ms`**. Nếu người nói nói tiếp thì hủy kết quả cũ và gửi lại cả câu; nếu im luôn thì lấy kết quả dùng ngay (tiết kiệm **~500 ms**). |
| **P0** | `server.py` | `144` | FastAPI backend (`127.0.0.1:8000`), tự nạp `.env`, chạy AI trong `run_in_threadpool` (không làm đơ Dashboard hay dịch sớm khác), tự bật `warm_up_loop` giữ nóng giọng đọc & kết nối Gemini. Endpoints: `/`, `/health`, `/api/state`, `/api/telemetry`, `/api/clear`, `/translate`. |
| **P0** | `services/real_ai.py` | `298` | **Lõi AI 2 chiều:** `normalize_mic_pcm()` (khử DC dư, bỏ im lặng `peak < 30`, auto-gain cap `×16`); gọi Gemini **1 lượt duy nhất** (`thinkingBudget: 0`, khóa JSON trung lập **`source_text` / `translated_text` / `lang` / `target_lang`**) nhận diện giọng 3 miền/dân tộc & dịch `Việt ↔ Anh`. Giữ tiến trình Windows SAPI5 nóng (`_WarmSapiTTS`, **`~10–20 ms`**) cho tiếng Anh và rẽ nhánh sang `tts_vi_pcm` cho tiếng Việt; tách `en_text` (có dấu) và `lcd_text` (ASCII). |
| **P0** | `services/vi_tts.py` | `77` | **TTS tiếng Việt tự nhiên (`EN → VI`):** tách đoạn `≤ 180` ký tự, gọi Google Translate TTS qua `requests.Session()` keep-alive (`~145–165 ms` khi ấm), giải mã MP3 → PCM `16 kHz` mono int16 trong RAM bằng `av` (PyAV), chuẩn hóa 75% peak, fallback im lặng an toàn nếu rớt mạng. |
| **P1** | `services/dashboard_state.py` | `124` | `DashboardStore` (thread-safe, lưu 30 câu gần nhất + thông số FPGA) và `TelemetryClient` gửi HTTP trên **daemon thread + queue** để tuyệt đối không làm trễ vòng lặp UART. |
| **P1** | `static/dashboard.html` | `226` | Live Demo Dashboard dark-mode thuần HTML/CSS/JS (0 CDN), tự động polling `GET /api/state` mỗi `250 ms` hiển thị trạng thái, câu gốc/bản dịch, ngôn ngữ/phương ngữ, độ trễ AI/TTS/E2E, mức FIFO, lỗi CRC/OVF/UND và công tắc `SW`. |

---

### Nhóm 4 — Kiểm chứng & Benchmark (lấy số liệu dẫn chứng)

| Ưu tiên | File | Số dòng | Nội dung chứng minh |
| :---: | :--- | :---: | :--- |
| **P2** | `tb/tb_adaptive_vad.v` | `103` | Testbench `xsim` cho `adaptive_vad` + `hp_filter` (khởi động mic toàn 0, nền ồn lớn, nghỉ 700 ms không cắt, tiếng động 30 ms không reset đếm, im 800 ms mới chốt, ồn tăng đột ngột tự kết thúc, cắt 12 s, PTT, lọc DC/giữ 1 kHz). |
| **P2** | `tb/tb_vad_ring.v` | `174` | Kiểm tra tích hợp `energy_vad` + `mic_ring_uplink` (giữ đúng 30 khung pre-roll và cờ `flags` đầu/cuối câu). |
| **P2** | `tb/tb_frame.v` | `289` | Kiểm tra trọn vòng `frame_tx → uart_tx → uart_rx → frame_rx` (khung hợp lệ, khung 0 byte, bắt lỗi CRC/LEN/timeout). |
| **P2** | `tools/bench_models.py` | `227` | Công cụ benchmark 7 model Gemini — căn cứ chốt `gemini-2.5-flash` (Google alias sang `gemini-3.5-flash-lite`: **16/16 đúng**, **2/2 bỏ qua ồn**, **0 lỗi**, `2.29 s` median). |

---

## 4. Danh sách file KHÔNG cần đọc (đỡ tốn thời gian)

- **RTL cũ / phụ trợ đơn giản:** `rtl/energy_vad.v` *(VAD V1 cũ, V3 đã thay bằng `adaptive_vad.v`)*, `rtl/sync_2ff.v`, `rtl/debounce.v`, `rtl/gain_sat.v`, `rtl/vu_meter.v`, `rtl/sine_gen.v`.
- **Services phụ:** `services/mac_tts.py` *(chỉ dùng trên macOS)*, `services/mock_ai.py` *(chế độ giả lập offline `MOCK_AI=1`)*.
- **Tools phụ:** `tools/make_test_voices.py`, `tools/make_vad_cases.py`, `tools/vad_report.py`, `tools/sim_e2e.py`, `tools/play_wav.py`, `tools/record_wav.py`, `tools/selftest_uart.py`.

---

## 5. Gợi ý chia 3 vai trò trình bày

1. **Bạn 1 — Phần cứng, Âm thanh & VAD V3:** đọc kỹ `top.v`, `audio_subsystem.v`, `adaptive_vad.v`, `hp_filter.v`, `mic_ring_uplink.v`, `pcm_fifo.v`, `constr/basys3.xdc`, `tb_adaptive_vad.v`.
2. **Bạn 2 — Giao thức UART 2 Mbps, FSM & Ngoại vi:** đọc kỹ `proto_handler.v`, `frame_rx.v`, `frame_tx.v`, `crc8.v`, `uart_rx.v`, `uart_tx.v`, `lcd1602.v`, `i2c_master.v`, `seg7.v`, `tb_frame.v`.
3. **Bạn 3 — PC Backend, Dịch sớm, AI 2 chiều & Dashboard:** đọc kỹ `uart_bridge.py`, `early_translate.py`, `server.py`, `real_ai.py`, `vi_tts.py`, `dashboard_state.py`, `dashboard.html`, `bench_models.py`.

---

## 6. 8 câu hỏi giám khảo hay hỏi nhất (Q&A Cheat Sheet)

1. **Vì sao không mất âm tiết đầu câu khi dùng tự động phát hiện giọng nói (Auto VAD)?**
   → Nhờ `mic_ring_uplink.v` dùng vòng đệm `16 KB` BRAM giữ **`300 ms` pre-roll** (30 khung); khi VAD bật, mạch gửi ngược lại 30 khung trước đó kèm câu nói.
2. **Làm sao chống tiếng ồn nền kích nhầm và chống vọng loa thu ngược vào mic?**
   → 3 lớp trên FPGA: `dc_blocker` + 2 tầng `hp_filter` (khử ù/gió), `adaptive_vad` tự bám `noise_floor` + ngưỡng trễ + bỏ tiếng động ngắn `≤ 30 ms`, và `guard_cnt` **`300 ms`** tắt mic sau khi loa ngừng phát.
3. **Làm sao vừa ngắt nghỉ lấy hơi không bị cắt câu, vừa đạt tốc độ phản hồi ≤ 3 giây?**
   → FPGA chờ im `800 ms` để không cắt ngang, nhưng PC (`early_translate.py`) dịch sớm ngay từ mốc **`300 ms`**; kết hợp gọi Gemini 1 lượt (`thinkingBudget=0`), SAPI5 giữ nóng (`~10–20 ms`) và UART `2 Mbps`.
4. **Cơ chế chống tràn bộ đệm / đứt tiếng khi phát âm thanh ra loa là gì?**
   → `proto_handler.v` gửi gói `STATUS` mỗi `20 ms` chứa `fifo_free` của FIFO `32 KB` BRAM; `uart_bridge.py` (`CreditController`) chỉ bơm thêm gói khi còn đủ chỗ trống, còn `spk_player.v` đợi đủ `3200 B` (100 ms) mới bắt đầu phát.
5. **Nếu đường truyền UART 2 Mbps bị nhiễu bit hoặc rút nóng LCD thì mạch có treo không?**
   → Không. Mọi khung đều có `CRC8` (đa thức `0x07`) và timeout tự đồng bộ lại (`frame_rx.v`). `i2c_master.v` chạy chế độ write-only bỏ qua ACK nên rút nóng LCD không bao giờ treo FSM.
6. **Vì sao không dùng IP Vivado hay MicroBlaze?**
   → 100% Verilog-2001 thuần, FIFO/ring tự suy luận BRAM từ mảng `reg`, toàn hệ thống dùng 1 miền clock `100 MHz` + clock-enable → gọn, dễ kiểm chứng, dư nhiều tài nguyên FPGA để mở rộng.
7. **Dịch 2 chiều Việt ↔ Anh tự động hoạt động thế nào mà không tốn thêm lượt gọi AI?**
   → Trong cùng 1 request Gemini (`real_ai.py`), prompt dùng khóa trung lập `source_text` / `translated_text` / `lang` / `target_lang`. Server tự rẽ nhánh SAPI5 (Anh, ~10–20 ms) hoặc `vi_tts.py` (Việt, ~145–165 ms khi ấm), đồng thời tách `en_text` (có dấu cho Dashboard) và `lcd_text` (ASCII cho LCD1602).
8. **Nếu phòng thi ồn hoặc mất mạng thì demo xử lý thế nào?**
   → Môi trường quá ồn có thể tăng ngưỡng `SW[1:0]` hoặc gạt **`SW4=1` chuyển sang giữ nút `BTNC` nói (PTT)** để chốt câu tức thì; mất mạng có thể bật fallback offline `MOCK_AI=1` để vẫn demo trọn vòng phần cứng.
