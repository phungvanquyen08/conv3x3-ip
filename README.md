# IP tích chập 3×3 INT8 trên FPGA Zynq

## Tổng quan

`conv3x3_ip` là khối IP thực hiện tích chập 3×3, ReLU và max-pool 2×2 trên số nguyên 8 bit, dùng để tăng tốc lớp tích chập của mạng CNN. IP được mô tả bằng SystemVerilog, đóng gói cho Vivado IP Integrator, hoạt động ở 100 MHz trên kit EBAZ4205 (Zynq XC7Z010) và được bộ xử lý ARM điều khiển qua giao tiếp AXI4-Lite.

| Thông số | Giá trị |
|---|---|
| Đầu vào | Ảnh xám 16×16, 4 bộ lọc 3×3, kiểu INT8 |
| Đầu ra | 4 bản đồ đặc trưng 7×7, tổng cộng 196 giá trị |
| Thời gian tính | 263 chu kỳ mỗi ảnh, tương đương 2,63 µs |
| Tham số `LANES` | 1 hoặc 4 bộ lọc song song; hệ thống trên kit dùng 4 |

Báo cáo đầy đủ: [BaoCao.pdf](BaoCao.pdf).

## Video demo

Suy luận 360 ảnh kiểm thử trên kit:

https://github.com/user-attachments/assets/3a4e2a66-2d31-4815-b870-65ef80c3da64

Nhận dạng chữ số vẽ trực tiếp trên máy tính:

https://github.com/user-attachments/assets/d607ae8d-6428-4400-9f2d-dc8fa329a696


## Kiến trúc

![Kiến trúc của khối IP](docs/kien_truc.png)

*Kiến trúc của khối IP với bốn bộ lọc. Nét liền: dữ liệu; nét đứt: điều khiển.*

| Khối | Chức năng |
|---|---|
| `axi_lite_slave` | Bắt tay AXI4-Lite, ghép địa chỉ và dữ liệu ghi, tạo phản hồi |
| `conv3x3_ip` | Giải mã địa chỉ, thanh ghi lệnh và hệ số, bộ nhớ ảnh và bộ nhớ kết quả |
| `conv3x3_core` | Điều khiển trình tự đọc ảnh, ghép cửa sổ với các kênh lọc |
| `window3x3` | Hai bộ đệm dòng, tạo cửa sổ 3×3 mới ở mỗi chu kỳ |
| `filter_lane` | Một kênh lọc, gồm `conv_mac9`, `relu_requant` và `maxpool2x2` nối tiếp |
| `conv_mac9` | Chín phép nhân song song và cộng dồn |
| `relu_requant` | Cộng bias, ReLU, lượng tử hóa lại về 8 bit có làm tròn và bão hòa |
| `maxpool2x2` | Lấy giá trị lớn nhất trong mỗi ô 2×2 |

Lõi tính toán là đường ống bảy tầng, mỗi chu kỳ nhận một điểm ảnh. Bộ đệm dòng giảm số lần đọc ảnh từ 1.764 xuống 256. Bốn kênh lọc dùng chung một khối tạo cửa sổ nên thời gian tính không đổi khi tăng từ một lên bốn bộ lọc.

## Thử nghiệm trên kit

### Hệ thống

![Block Design của hệ thống](docs/block_design.png)

*Block Design trong Vivado. IP được đặt tại địa chỉ `0x40000000`.*

### Hiệu năng

Bốn bộ lọc được áp dụng cho một ảnh 16×16. Phần mềm so sánh chạy trên bộ xử lý ARM Cortex-A9 667 MHz của cùng kit, biên dịch với mức tối ưu `-O2`. Thời gian là trung bình của 500 lượt; thời gian của IP bao gồm nạp ảnh, nạp hệ số, tính toán và đọc kết quả qua AXI4-Lite.

| Cấu hình | Thời gian (µs) | So với C trực tiếp | So với C tối ưu |
|---|---|---|---|
| C viết trực tiếp | 197,51 | 1,00× | – |
| C tối ưu | 36,54 | 5,41× | 1,00× |
| **IP** | **30,66** | **6,44×** | **1,19×** |
| IP, dùng lại hệ số đã nạp | 26,67 | 7,41× | 1,37× |

### Ứng dụng nhận dạng chữ số

IP được dùng làm lớp tích chập của một mạng CNN nhỏ. Chữ số được vẽ trên máy tính và gửi xuống kit qua UART; IP tính 196 đặc trưng, bộ xử lý ARM tính lớp phân loại và trả về kết quả.

![Chương trình nhận dạng chữ số](docs/nhan_dang_chu_so.png)

Kết quả trên 360 ảnh kiểm thử ([soc/ket_qua_360.txt](soc/ket_qua_360.txt)):

| Hạng mục | Kết quả |
|---|---|
| Nhận dạng đúng | 341/360 (94,72%) |
| Đặc trưng do IP tính trùng với phần mềm C trên ARM | 360/360 ảnh |
| Đặc trưng và điểm phân loại trùng với mô hình Python | 360/360 ảnh |

## Kiểm chứng và tài nguyên

| Hạng mục | Kết quả |
|---|---|
| Mô phỏng khối IP | 1.531 ảnh, trùng từng bit ở mọi tầng ([sim/ket_qua.md](sim/ket_qua.md)) |
| Kiểm tra giao tiếp bằng AXI VIP | 612 phép kiểm tra, 0 lỗi |
| Tài nguyên toàn hệ thống | 4.310 LUT (24,49%), 2.344 FF (6,66%), không dùng DSP và Block RAM ([soc/util.rpt](soc/util.rpt)) |
| Timing toàn hệ thống | WNS +0,602 ns ở 100 MHz ([soc/timing.rpt](soc/timing.rpt)) |

## Hạn chế

- Lõi tính toán chỉ chiếm 8,6% thời gian xử lý, phần còn lại là truyền dữ liệu qua AXI4-Lite và điều khiển. Với một bộ lọc, IP chậm hơn C tối ưu (20,57 µs so với 9,16 µs).
- Kích thước ảnh cố định 16×16, một kênh vào.
- Bộ xử lý chờ kết quả bằng cách đọc thanh ghi trạng thái, IP chưa hỗ trợ ngắt.

## Cấu trúc mã nguồn

```
rtl/      mã nguồn IP, module trên cùng: conv3x3_axi.v
ip_repo/  IP đã đóng gói cho Vivado, cùng mã nguồn với rtl/
tb/       testbench
sim/      script mô phỏng; model/: mô hình tham chiếu và huấn luyện bằng Python
soc/      Block Design, bitstream, XSA, firmware, báo cáo Vivado, kết quả đo trên kit
sw/       fw/: phần mềm nhúng C; pc/: chương trình Python trên máy tính
```

## Hướng dẫn sử dụng

**Yêu cầu:** Vivado và Vitis 2022.2; Python 3 với `numpy`, `pillow`, `matplotlib`, `pyserial`, `scikit-learn`.

**Mô phỏng** trong cửa sổ lệnh đã nạp `settings64.bat` của Vivado:

```
cd sim
run_xsim.bat core 4 gui
run_xsim.bat ip 4 batch
```

Tham số lần lượt là testbench (`core`, `ip`), số bộ lọc (1, 4) và chế độ (`gui`, `batch`). Kiểm tra bằng AXI VIP được chạy từ Tcl Console của Vivado: `source <thư mục repo>/sim/run_axi_vip.tcl`.

**Dựng lại hệ thống** trong Vivado:

1. Tạo project cho chip `xc7z010clg400-1` và thêm `ip_repo/` tại Settings → IP → Repository.
2. Chạy `source <thư mục repo>/soc/design_1.tcl` trong Tcl Console để tạo Block Design.
3. Tạo HDL Wrapper, chạy Generate Bitstream và xuất phần cứng kèm bitstream.

**Chạy trên kit:**

1. Trong Vitis, tạo platform (standalone, `ps7_cortexa9_0`) từ `soc/conv3x3_ebaz4205.xsa` và một ứng dụng trống.
2. Thêm toàn bộ `sw/fw/` vào thư mục `src` của ứng dụng, biên dịch ở cấu hình Release và nạp qua JTAG.
3. Đóng Serial Terminal, sau đó chạy chương trình trên máy tính:

```
python sw\pc\digit_demo.py
python sw\pc\eval_360.py --port COM3
```
