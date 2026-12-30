#include "conv_sw.h"

/* ---------- Ban viet thang theo cong thuc ---------- */

/* Tinh mot o dau ra: 4 cua so 3x3, moi cua so 9 phep nhan cong, roi lay gia tri lon nhat. */
static int pixel_one(const int8_t *img, const int8_t *w, int32_t bias, int shift, int row, int col)
{
    int best = 0;
    int half = shift ? (1 << (shift - 1)) : 0;

    for (int p = 0; p < 4; ++p) {
        int y = 2 * row + (p / 2);
        int x = 2 * col + (p % 2);
        int sum = bias;
        for (int t = 0; t < 9; ++t)
            sum += (int)img[16 * (y + (t / 3)) + x + (t % 3)] * (int)w[t];
        int value = (sum > 0) ? ((sum + half) >> shift) : 0;
        if (value > 127)
            value = 127;
        if (value > best)
            best = value;
    }
    return best;
}

__attribute__((noinline))
void conv_sw_one(const int8_t *img, const int8_t *w, int32_t bias, uint8_t shift, uint8_t out[49])
{
    for (int r = 0; r < 7; ++r)
        for (int c = 0; c < 7; ++c)
            out[7 * r + c] = (uint8_t)pixel_one(img, w, bias, (int)shift, r, c);
}

__attribute__((noinline))
void conv_sw_four(const int8_t *img, const int8_t w[36], const int32_t bias[4],
                  const uint8_t shift[4], uint8_t out[196])
{
    for (int k = 0; k < 4; ++k)
        for (int r = 0; r < 7; ++r)
            for (int c = 0; c < 7; ++c)
                out[4 * (7 * r + c) + k] =
                    (uint8_t)pixel_one(img, w + 9 * k, bias[k], (int)shift[k], r, c);
}

/* ---------- Ban toi uu cho CPU ---------- */

/* 9 phep nhan cong cua mot cua so, mo san vong lap: khong con phep chia, khong re nhanh. */
#define SUM9(x) (w0 * a[(x)] + w1 * a[(x) + 1] + w2 * a[(x) + 2] + \
                 w3 * b[(x)] + w4 * b[(x) + 1] + w5 * b[(x) + 2] + \
                 w6 * c[(x)] + w7 * c[(x) + 1] + w8 * c[(x) + 2])

/* ReLU + lam tron + bao hoa [0,127]. Gop hang so lam tron vao bias tu truoc:
 * neu tong goc <= 0 thi (tong + half) >> shift <= 0, nen chi can chan duoi tai 0. */
static inline int clamp127(int v)
{
    if (v < 0)
        return 0;
    return (v > 127) ? 127 : v;
}

static inline void conv_opt_core(const int8_t *img, const int8_t *w, int32_t bias,
                                 unsigned shift, uint8_t *out, unsigned step)
{
    const int w0 = w[0], w1 = w[1], w2 = w[2];
    const int w3 = w[3], w4 = w[4], w5 = w[5];
    const int w6 = w[6], w7 = w[7], w8 = w[8];
    const int base = bias + (shift ? (1 << (shift - 1)) : 0);

    for (int y = 0; y < 7; ++y) {
        int best[7] = {0, 0, 0, 0, 0, 0, 0};
        for (int half = 0; half < 2; ++half) {
            const int8_t *a = img + 16 * (2 * y + half);
            const int8_t *b = a + 16;
            const int8_t *c = b + 16;
            for (int x = 0; x < 7; ++x) {
                int left = clamp127((base + SUM9(0)) >> shift);
                int right = clamp127((base + SUM9(1)) >> shift);
                int m = (left > right) ? left : right;
                if (m > best[x])
                    best[x] = m;
                a += 2;
                b += 2;
                c += 2;
            }
        }
        for (int x = 0; x < 7; ++x) {
            *out = (uint8_t)best[x];
            out += step;
        }
    }
}

__attribute__((noinline))
void conv_sw_opt_one(const int8_t *img, const int8_t *w, int32_t bias, uint8_t shift, uint8_t out[49])
{
    conv_opt_core(img, w, bias, shift, out, 1U);
}

__attribute__((noinline))
void conv_sw_opt_four(const int8_t *img, const int8_t w[36], const int32_t bias[4],
                      const uint8_t shift[4], uint8_t out[196])
{
    for (unsigned k = 0; k < 4U; ++k)
        conv_opt_core(img, w + 9U * k, bias[k], shift[k], out + k, 4U);
}
