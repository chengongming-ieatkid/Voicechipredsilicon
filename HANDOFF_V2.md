# HANDOFF V2 — VoiceBridge Chip Challenge 2026

> Cập nhật: `2026-12-25`. Dành cho agent (Antigravity / Claude / Copilot) làm tiếp trên máy khác.
> Đọc file này trước, rồi đọc `README.md` (kiến trúc, chân, giao thức) và `HANDOFF.md` (trạng thái cũ).
> Chỗ nào hai file kia mâu thuẫn với file này thì theo file này.

## 1. Tóm tắt
- **Mục tiêu:** dịch giọng nói Việt → Anh trên FPGA Basys 3 + PC. Hướng hiện tại: **không bấm nút vẫn nghe đúng, có lọc nhiễu**.
- **Bản gốc** đã chạy trọn vòng trên board thật (theo `HANDOFF.md`).
- **Bản test V2** thêm lọc nhiễu và VAD tự bám ồn nền trên FPGA. Đã qua mô phỏng và đạt timing, **CHƯA chạy trên board thật**.
- **Phần PC chưa sửa gì**, trừ TTS cho macOS. Danh sách việc ở mục 6.

## 2. Lấy code
```
git clone -b feat/macos-setup https://github.com/chengongming-ieatkid/Voicechipredsilicon.git
```
| Nhánh | Nội dung |
| :--- | :--- |
| `main` | Code gốc của nhóm (`fb8c9c0`) |
| `feat/macos-setup` | Code gốc + `b4c23af` (cài đặt macOS) + `8c9088b` (bản test V2) |

**File nạp board có sẵn trong repo: `bitstream/voicebridge_test_v2.bit`**, không cần build lại.

Không có trên GitHub: `.env` (chứa API key, tự tạo từ `.env.example`) và thư mục `build/`.

**Vai trò hai máy:** Windows là máy chạy và demo (nạp board, chạy Python). Mac chỉ để đọc code và debug.

## 3. Bản test V2 thay đổi gì trên FPGA
Bật/tắt bằng tham số `VAD_V2` của `top`: `0` (mặc định) = mạch gốc, `1` = bản test.

```text
i2s_rx → dc_blocker → [hp_filter SHIFT=5] → gain_sat ─┬→ vu_meter (LED, Mode 3)
                                                      ├→ mic_ring_uplink → UART → PC
                                                      └→ [hp_filter SHIFT=4] → [vu_meter] → [adaptive_vad]
```
(khối trong ngoặc vuông là phần mới)

| File | Nội dung |
| :--- | :--- |
| `rtl/hp_filter.v` (mới) | Lọc thông cao bậc 2; mỗi tầng cắt ~80 Hz (`SHIFT=5`, tiếng gửi PC) hoặc ~160 Hz (`SHIFT=4`, chỉ cho VAD) |
| `rtl/adaptive_vad.v` (mới) | VAD tự bám ồn nền, thay `energy_vad` khi `VAD_V2=1` |
| `rtl/audio_subsystem.v`, `rtl/top.v` | Ghép khối mới; nghỉ 300 ms sau khi loa/beep dừng và ghi im lặng vào pre-roll trong lúc đó |
| `tb/tb_adaptive_vad.v` (mới) | Testbench cho hai khối mới |
| `scripts/build_test_v2.tcl` (mới) | Build ra `build/voicebridge_test_v2.bit`, không ghi đè bản full |

**Cách `adaptive_vad` hoạt động:**
- Ồn nền = giá trị nhỏ nhất của năng lượng đã làm mượt trong ~2,6–3,2 s gần nhất.
- Bật khi 4 khung (40 ms) liên tiếp vượt ngưỡng bật. Tắt sau 70 khung (700 ms) dưới ngưỡng tắt.
- Tự chốt câu ở 1200 khung (12 s) để không kẹt ở LISTEN.
- Bỏ 48 khung đầu sau reset, bắt đầu nghe từ khung 60 (0,6 s). Lý do: INMP441 xuất toàn 0 lúc khởi động; nếu học đoạn này thì ồn nền = 0 và VAD kích nhầm. **Đừng bỏ đoạn này.**
- Xung kết thúc câu phải ra đúng 1 chu kỳ sau `frame_valid`. Nếu trễ hơn, gói cuối có thể mất cờ `0x04`. **Đừng thêm pipeline vào đoạn quyết định.**

**Ý nghĩa `SW[1:0]` trong V2** (hệ số nhân với ồn nền; các công tắc khác giữ nguyên):

| `SW[1:0]` | Bật | Tắt | Dùng khi |
| :---: | :---: | :---: | :--- |
| `00` | ×2 | ×1,5 | Nói nhỏ, hay mất đầu câu |
| `01` | ×3 | ×1,75 | Mặc định |
| `10` | ×4 | ×2 | Hay kích nhầm |
| `11` | ×6 | ×3 | Rất ồn, nói sát mic |

## 4. Kết quả đã kiểm tra
**Testbench `xsim`:** 6/6 PASS (5 cũ + `tb_adaptive_vad`).

**Implementation (Vivado 2025.2):**

| | Bản full | Bản test V2 |
| :--- | :---: | :---: |
| WNS / WHS | +0,565 / +0,067 ns | +0,679 / +0,064 ns |
| LUT / FF | 1699 / 1618 | 2431 / 2195 |
| BRAM / DSP | 12×RAMB36 + 2×RAMB18 / 1 | 12×RAMB36 + 2×RAMB18 / 2 |
| Latch, lỗi DRC, lỗi route | 0 | 0 |

DRC chỉ có cảnh báo gợi ý pipeline cho DSP (`DPIP-1`, `DPOP-2`).

**Mô phỏng RTL cả khối âm thanh**, giọng đọc máy tiếng Việt trộn nhiễu, đưa vào qua I2S. Người nói từ 800 đến 3665 ms; `SW=0x0005`:

| Tình huống | Mạch gốc | V2 |
| :--- | :--- | :--- |
| Tiếng quạt, SNR 14 dB | Bật 930 ms, không kết thúc | 960 → 4360 ms |
| Ù điện 50/100 Hz, SNR 8 dB | Bật nhầm 20 ms, không kết thúc | 930 → 4370 ms |
| Giọng rất nhỏ | Không bắt được | 960 → 4350 ms |
| Vang 200 ms sau khi loa dừng | Tự kích sau 20 ms | Không kích |

**Mô hình Python 12 trường hợp** (4 loại nhiễu × 3 mức): mạch gốc tự kết thúc câu 8/12, V2 11/12. Trường hợp hỏng của V2 là tiếng đám đông ở SNR 8 dB (sẽ bị cắt ở 12 s). Ồn trắng SNR 8 dB với `SW[1:0]=01` bị mất khoảng 1 s đầu câu.

**Chưa kiểm tra:** board thật, giọng người thật, phòng thi thật, Gemini với tiếng đã qua `hp_filter`.

## 5. Build và nạp
**Build lại bản test trên Windows** (chỉ khi sửa RTL; chạy ở thư mục gốc repo):
```
C:\AMDDesignTools\2025.2\Vivado\bin\vivado.bat -mode batch -source scripts/build_test_v2.tcl
```
Script gốc và script này chỉ báo cáo setup; muốn xem hold thì mở `build/test_v2/post_route.dcp` rồi chạy `report_timing_summary`.

**Các file `.bit`:** (bản test có trong `bitstream/`, bản full chỉ có trên Mac)

| File | Kích thước | MD5 |
| :--- | :---: | :--- |
| `voicebridge_test_v2.bit` | 723.569 B | `343376b7e418543cd0561796f740a8f8` |
| `voicebridge_full.bit` | 636.265 B | `25be2fbbf76cad5b8dd075e4137e3f84` |

**Lưu ý:** `voicebridge_full.bit` trên Mac được build lại từ `main`, chưa nạp board. Bản full **đã chạy ổn trên board** là file nằm ở máy Windows của nhóm. Giữ file đó, **không ghi đè** (`scripts/build.tcl` ghi đè đúng tên này).

**Nạp:** `JP1 = JTAG` → Vivado Hardware Manager → Auto Connect → Program Device → chọn `bitstream/voicebridge_test_v2.bit`. Trên Mac: `openFPGALoader -b basys3 bitstream/voicebridge_test_v2.bit`. Cách này nạp vào SRAM, tắt nguồn là mất.

**Công tắc:** chỉ gạt lên `SW2` và `SW0`. Nạp xong giữ im lặng khoảng 1 giây.

## 6. Việc cần làm tiếp (theo thứ tự ưu tiên)

### 6.1. Thử V2 trên board
So V2 với bản full, mỗi bản cùng 20–30 câu: phòng yên, bật quạt, ngập ngừng 0,5 s giữa câu, nói nhỏ, để im 1 phút xem có tự kích không. Bấm giờ bằng tay từ lúc nói xong tới lúc loa phát (xem 6.5). Lưu `build/last_utt.wav` của câu sai, vì file bị ghi đè sau mỗi câu; hoặc chạy bridge với `--save-dir`.

### 6.2. Sửa hụt tiếng loa (`tools/play_wav.py:73`, `uart_bridge.py:163`)
- **Lỗi:** `CreditController.on_status()` đặt `sent_since_status = 0` mỗi khi nhận STATUS, quên phần dữ liệu đã gửi nhưng chưa được tính trong `fifo_free` (STATUS cũ tới 20 ms, cộng FTDI gom 16 ms). FIFO 32 KB có thể tràn, mất tiếng.
- **Dấu hiệu:** `overflow` tăng tới 255 (đếm theo byte). Mô hình ước tính mất từ ~26 ms đến hơn nửa câu, tùy bộ đệm USB.
- **Hướng sửa:** giữ kiểm tra credit, thêm điều tốc theo thời gian: `đã_gửi − 32000 × (giây kể từ PLAY_START) ≤ 24576` byte; trước `PLAY_START` coi số giây bằng 0.
- **Nghiệm thu:** phát câu 5–8 s, `overflow` và `underrun` không tăng.

### 6.3. Server bị chặn khi dịch (`server.py:98`)
`async def translate` gọi hàm chặn (Gemini + TTS), nên dashboard và telemetry đứng trong lúc dịch. Đưa phần xử lý vào `fastapi.concurrency.run_in_threadpool`.

### 6.4. Lọc và chặn tiếng động phía PC (`services/real_ai.py:128`)
- Thêm Butterworth thông dải 120–7200 Hz (`scipy.signal`, dạng `sos`) trước bước chuẩn hóa. Đo trên mô phỏng: ù điện +12,7 dB, quạt +4,2 dB, ồn trắng +0,5 dB, đám đông 0 dB.
- Ngưỡng `peak < 30` gần như không chặn được gì, và auto-gain ×16 khuếch đại cả nhiễu. Cần kiểm tra có giọng người trước khi gọi Gemini. Gợi ý Silero VAD; **chưa kiểm tra** `onnxruntime` có chạy trên Python 3.14 không.
- `uart_bridge.py:198` bỏ câu `< 6400 B`, nhưng câu nào cũng ≥ 80 khung (25.600 B) ở mạch gốc, ≥ 100 khung ở V2, nên điều kiện này không bao giờ đúng ở chế độ tự động. Phải tính trên phần có giọng.
- Cắt khoảng lặng chỉ giảm ~17% dung lượng với câu 3 s, không phải ≥ 25% như `HANDOFF.md`.
- Tránh trừ phổ mạnh: dễ méo giọng. Muốn dùng thì so trên file thu thật.

### 6.5. Độ trễ
- Số ms hiển thị tính từ `SPEECH_END`, **thiếu** khoảng chờ im lặng: 500 ms ở mạch gốc, 700 ms ở V2. Giám khảo tính từ lúc nói xong.
- **Gửi sớm:** PC nhận `AUDIO_UP` theo thời gian thực, nên có thể tự phát hiện im 300 ms và gọi Gemini ngay; nếu người nói tiếp thì bỏ kết quả và gửi lại cả câu. Ước tính tổng 1,4–2,2 s, chưa đo. Đổi lại tốn thêm lượt gọi API miễn phí.
- `requests.Session()` trong `uart_bridge.py` gần như không giúp gì: đó là kết nối nội bộ. Kết nối tới Gemini đã dùng `Session` sẵn.
- Dashboard nên hiện trung bình 5 câu gần nhất (đúng luật chấm).

### 6.6. Rủi ro còn lại
- Máy đang ở THINK mà `uart_bridge.py` tắt thì FPGA kẹt ở THINK, VAD không chạy. Bấm `BTNL` để thoát.
- Người nói tiếp khi máy đã ở THINK thì phần đó bị bỏ, vì VAD tắt ở THINK/SPEAK.
- Mạch gốc không giới hạn độ dài câu: ồn vượt ngưỡng thì nghe mãi. V2 đã xử lý.

## 7. Quy tắc
- Giữ các ràng buộc trong `README.md` mục 8: Verilog-2001 thuần, không IP/CPU, 1 clock 100 MHz, reset đồng bộ, mỗi file `< 300` dòng, chỉ API miễn phí.
- `uart_bridge.py` đang 291 dòng, `real_ai.py` 278 dòng: code mới nên đặt ở file riêng.
- Mặc định `VAD_V2 = 0`. Chỉ đổi mặc định khi V2 đã thắng trên board thật.
- Sửa RTL thì chạy lại đủ 6 testbench và kiểm tra cả WNS lẫn WHS ≥ 0.
- Không in, không commit API key. Key cũ từng bị dán vào chat: tạo key mới.
- Hỏi người dùng trước khi push hoặc gộp vào `main`.

## 8. Khác nhau giữa hai máy
| | Windows | macOS |
| :--- | :--- | :--- |
| Python | Global 3.14, `pip install -r requirements.txt` | `.venv/bin/python` |
| TTS | SAPI5, ~13–32 ms/câu | `say`, ~0,9–1,1 s/câu |
| Vivado | Cài trực tiếp | Docker, không thấy USB nên nạp bằng `openFPGALoader` |
| Dùng để demo | **Có** | Không nên, TTS chậm |

`services/real_ai.py` tự chọn TTS theo hệ điều hành, không cần cấu hình.

**Chạy trên Windows** (2 terminal; đổi `COM18` cho đúng cổng):
```
python server.py --port 8000
python uart_bridge.py --port COM18 --baud 2000000 --server http://127.0.0.1:8000
```

## 9. Câu lệnh mở đầu gợi ý cho agent
> Đọc `HANDOFF_V2.md`, `README.md`, `HANDOFF.md`. Tóm tắt lại trạng thái, rồi làm mục 6.2 trước. Không sửa RTL, không ghi đè `build/voicebridge_full.bit`, hỏi tôi trước khi push.
