/* Nhan dang chu so 0-9 chay tron tren kit:
 *   anh 16x16 -> IP conv3x3_ip (4 bo loc, ReLU, MaxPool) -> 196 dac trung
 *             -> ARM tinh lop tuyen tinh 196x10 -> argmax -> chu so.
 */
#ifndef DIGIT_CNN_H
#define DIGIT_CNN_H

#include "conv3x3.h"

/* Lop tuyen tinh + argmax tren ARM. scores[10] la diem tung lop. Tra ve chu so 0..9. */
int digit_classify(const uint8_t features[196], int32_t scores[10]);

/* Phong anh goc 8x8 (0..16) thanh anh INT8 16x16 (0..64) giong luc huan luyen. */
void digit_upsample(const uint8_t src[64], int8_t dst[256]);

/* Chay 360 anh kiem thu luu san trong chuong trinh, in do chinh xac. 0 = PASS. */
int test_digits(const conv_device *dev, unsigned lanes);

/* Do thoi gian nhan dang tron ven mot anh: CPU va FPGA. 0 = PASS. */
int bench_digit(const conv_device *dev, unsigned lanes, unsigned iters);

/* Giao thuc nhi phan UART voi ung dung Python tren PC. */
void run_uart_bridge(const conv_device *dev, unsigned lanes);

#endif /* DIGIT_CNN_H */
