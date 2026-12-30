/* Hai ban phan mem C cua lop Conv3x3 + bias + ReLU + dich lam tron + MaxPool 2x2.
 * Dung de doi chieu ket qua va so sanh toc do voi IP conv3x3_ip.
 *   conv_sw_*      : ban viet thang theo cong thuc, de doc.
 *   conv_sw_opt_*  : ban toi uu cho CPU (mo vong lap 3x3, tinh tuan tu theo hang).
 * Hai ban cho ket qua giong het nhau khi |bias| < 2^30.
 */
#ifndef CONV_SW_H
#define CONV_SW_H

#include <stdint.h>

/* Mot bo loc: 16x16 -> 7x7. */
void conv_sw_one(const int8_t *img, const int8_t *w, int32_t bias, uint8_t shift, uint8_t out[49]);
void conv_sw_opt_one(const int8_t *img, const int8_t *w, int32_t bias, uint8_t shift, uint8_t out[49]);

/* Bon bo loc: 16x16 -> 7x7x4, thu tu out[4*(7*hang+cot)+k], giong conv_four(). */
void conv_sw_four(const int8_t *img, const int8_t w[36], const int32_t bias[4],
                  const uint8_t shift[4], uint8_t out[196]);
void conv_sw_opt_four(const int8_t *img, const int8_t w[36], const int32_t bias[4],
                      const uint8_t shift[4], uint8_t out[196]);

#endif /* CONV_SW_H */
