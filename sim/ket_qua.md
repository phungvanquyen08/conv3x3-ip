# Kết quả mô phỏng

## XSim, Vivado 2022.2 (`run_xsim.bat`)

| Testbench | LANES | Nội dung đã kiểm | Kết quả |
|---|---|---|---|
| `tb_core` | 1 | Ảnh dốc với bộ lọc đơn vị, 64 ảnh ngắt quãng, reset giữa chừng, 263 chu kỳ mỗi ảnh | Đạt |
| `tb_core` | 4 | Như trên | Đạt |
| `tb_ip` | 1 | 91 ảnh, so từng tầng; thanh ghi, ABORT, chạy lại | Đạt |
| `tb_ip` | 4 | 91 ảnh một bộ lọc và 33 ảnh bốn bộ lọc | Đạt |

## AXI Verification IP (`run_axi_vip.tcl`)

IP đã đóng gói trong `ip_repo/`, LANES = 4, AXI VIP làm master: 612 phép kiểm tra, 0 lỗi.

## Verilator và Yosys (`run_verilator.sh`)

| Khối | Nội dung đã kiểm | Kết quả |
|---|---|---|
| `relu_requant` | 10.141 trường hợp biên với S từ 0 đến 31; chứng minh SAT trong bốn bước tính từ reset | Đạt |
| `axi_lite_slave` | 100.000 chu kỳ bắt tay ngẫu nhiên, 19.811 lần ghi, 20.596 lần đọc | Đạt |
| `conv3x3_core` | Như `tb_core` ở trên, LANES = 1 và 4 | Đạt |
| `conv3x3_ip` | 1.531 ảnh một bộ lọc với mỗi cấu hình, 393 ảnh bốn bộ lọc | Đạt |

Bốn lỗi được cài thử vào RTL (`check_mutations.py`) đều bị phát hiện:

| Vị trí | Lỗi cài | Dấu hiệu phát hiện |
|---|---|---|
| `window3x3.sv` | Cửa sổ hợp lệ sớm một cột | Sai tọa độ cửa sổ |
| `relu_requant.sv` | Bỏ phép làm tròn | Sai giá trị sau lượng tử hóa |
| `maxpool2x2.sv` | Kết thúc sớm | 261 chu kỳ thay vì 263 |
| `conv3x3_ip.sv` | Lệch byte khi ghi kết quả | Sai dữ liệu đọc về |
