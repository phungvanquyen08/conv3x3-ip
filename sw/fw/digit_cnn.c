#include "digit_cnn.h"
#include "bench.h"
#include "conv_sw.h"
#include "digit_data.h"

#define POLL_LIMIT 100000U
#define PL_CLK_MHZ 100U

static int8_t image[256];
static uint8_t feat_hw[196];
static uint8_t feat_sw[196];
static volatile uint32_t sink;

/* ==================== PHAN LOAI TREN ARM ==================== */

int digit_classify(const uint8_t features[196], int32_t scores[10])
{
    const int8_t *w = digit_head;
    int best = 0;

    for (int c = 0; c < 10; ++c)
        scores[c] = digit_offset[c];

    /* Dac trung bang 0 (rat nhieu do ReLU) khong dong gop gi nen bo qua. */
    for (int i = 0; i < 196; ++i, w += 10) {
        int32_t f = features[i];
        if (f == 0)
            continue;
        for (int c = 0; c < 10; ++c)
            scores[c] += f * w[c];
    }

    for (int c = 1; c < 10; ++c)
        if (scores[c] > scores[best])
            best = c;
    return best;
}

void digit_upsample(const uint8_t src[64], int8_t dst[256])
{
    for (int r = 0; r < 16; ++r)
        for (int c = 0; c < 16; ++c)
            dst[16 * r + c] = (int8_t)(4 * src[8 * (r / 2) + c / 2]);
}

/* ==================== TRICH DAC TRUNG BANG IP ==================== */

/* Nap anh + ca he so roi chay. */
static int fpga_full(const conv_device *dev, uint32_t *cycles)
{
    int rc = conv_load_frame(dev, image);
    if (rc == CONV_OK)
        rc = conv_four(dev, digit_kernel, digit_bias, digit_shift, feat_hw, cycles, POLL_LIMIT);
    return rc;
}

/* He so da nam trong IP: chi nap anh moi. Ban 1 lane khong giu duoc 4 bo he so. */
static int fpga_next(const conv_device *dev, unsigned lanes, uint32_t *cycles)
{
    int rc;
    if (lanes != 4U)
        return fpga_full(dev, cycles);
    rc = conv_load_frame(dev, image);
    if (rc == CONV_OK)
        rc = conv_four_reuse(dev, feat_hw, cycles, POLL_LIMIT);
    return rc;
}

static int fail(const conv_device *dev, const char *stage, int rc)
{
    xil_printf("FAIL %s rc=%d\r\n", stage, rc);
    if (rc == CONV_TIMEOUT)
        (void)conv_abort(dev);
    return 1;
}

static unsigned count_matches(void)
{
    unsigned n = 0U;
    for (int i = 0; i < 196; ++i)
        n += (feat_hw[i] == feat_sw[i]);
    return n;
}

/* ==================== [5] 360 ANH KIEM THU ==================== */

int test_digits(const conv_device *dev, unsigned lanes)
{
    static uint16_t confusion[10][10];
    uint32_t cycles = 0U;
    int32_t scores[10];
    unsigned correct = 0U, same_python = 0U, same_cpu = 0U;
    XTime t0, t1, total = 0;

    xil_printf("\r\n=== [5] DIGIT CNN, %u TEST IMAGES (LANES=%u) ===\r\n",
               (unsigned)DIGIT_TEST_COUNT, lanes);
    for (int r = 0; r < 10; ++r)
        for (int c = 0; c < 10; ++c)
            confusion[r][c] = 0U;

    for (unsigned n = 0U; n < DIGIT_TEST_COUNT; ++n) {
        int rc, pred;
        digit_upsample(digit_test_image + 64U * n, image);

        XTime_GetTime(&t0);
        rc = (n == 0U) ? fpga_full(dev, &cycles) : fpga_next(dev, lanes, &cycles);
        if (rc != CONV_OK)
            return fail(dev, "digit", rc);
        pred = digit_classify(feat_hw, scores);
        XTime_GetTime(&t1);
        total += t1 - t0;

        conv_sw_opt_four(image, digit_kernel, digit_bias, digit_shift, feat_sw);
        same_cpu += (count_matches() == 196U);
        same_python += (pred == (int)digit_test_pred[n]);
        correct += (pred == (int)digit_test_label[n]);
        ++confusion[digit_test_label[n]][pred];
    }

    xil_printf("Hang = nhan dung, cot = du doan\r\n      ");
    for (int c = 0; c < 10; ++c)
        xil_printf("%4d", c);
    xil_printf("\r\n");
    for (int r = 0; r < 10; ++r) {
        xil_printf("  %d : ", r);
        for (int c = 0; c < 10; ++c)
            xil_printf("%4d", (int)confusion[r][c]);
        xil_printf("\r\n");
    }

    uint32_t acc = ratio_x100((uint64_t)correct * 100ULL, DIGIT_TEST_COUNT);
    xil_printf("Accuracy on board  : %u/%u = %u.%02u%%\r\n", correct,
               (unsigned)DIGIT_TEST_COUNT, (unsigned)(acc / 100U), (unsigned)(acc % 100U));
    xil_printf("Features FPGA=CPU  : %u/%u images\r\n", same_cpu, (unsigned)DIGIT_TEST_COUNT);
    xil_printf("Prediction=Python  : %u/%u images\r\n", same_python, (unsigned)DIGIT_TEST_COUNT);
    xil_printf("IP cycles/image    : %u\r\n", (unsigned)cycles);
    xil_printf("Avg time/image     : ");
    print_us(ticks_to_us_x100(total, DIGIT_TEST_COUNT));

    if (same_cpu != DIGIT_TEST_COUNT || same_python != DIGIT_TEST_COUNT) {
        xil_printf("FAIL Digit CNN\r\n");
        return 1;
    }
    xil_printf("PASS Digit CNN\r\n");
    return 0;
}

/* ==================== DO THOI GIAN MOT ANH ==================== */

typedef struct {
    uint32_t cycles;      /* so chu ky loi IP */
    uint32_t cpu;         /* us*100: dac trung bang C viet thang */
    uint32_t cpu_opt;     /* us*100: dac trung bang C toi uu */
    uint32_t fpga;        /* us*100: nap anh + he so + chay + doc */
    uint32_t fpga_reuse;  /* us*100: nap anh + chay + doc (0 neu 1 lane) */
    uint32_t head;        /* us*100: lop tuyen tinh tren ARM */
} digit_times;

static int measure(const conv_device *dev, unsigned lanes, unsigned iters, digit_times *t)
{
    XTime t0, t1;
    int32_t scores[10];
    int rc = CONV_OK;

    XTime_GetTime(&t0);
    for (unsigned i = 0U; i < iters; ++i) {
        asm volatile("" : : "r"(image) : "memory");
        conv_sw_four(image, digit_kernel, digit_bias, digit_shift, feat_sw);
    }
    XTime_GetTime(&t1);
    t->cpu = ticks_to_us_x100(t1 - t0, iters);

    XTime_GetTime(&t0);
    for (unsigned i = 0U; i < iters; ++i) {
        asm volatile("" : : "r"(image) : "memory");
        conv_sw_opt_four(image, digit_kernel, digit_bias, digit_shift, feat_sw);
    }
    XTime_GetTime(&t1);
    t->cpu_opt = ticks_to_us_x100(t1 - t0, iters);

    XTime_GetTime(&t0);
    for (unsigned i = 0U; i < iters && rc == CONV_OK; ++i)
        rc = fpga_full(dev, &t->cycles);
    XTime_GetTime(&t1);
    if (rc != CONV_OK)
        return rc;
    t->fpga = ticks_to_us_x100(t1 - t0, iters);

    t->fpga_reuse = 0U;
    if (lanes == 4U) {
        XTime_GetTime(&t0);
        for (unsigned i = 0U; i < iters && rc == CONV_OK; ++i)
            rc = fpga_next(dev, lanes, &t->cycles);
        XTime_GetTime(&t1);
        if (rc != CONV_OK)
            return rc;
        t->fpga_reuse = ticks_to_us_x100(t1 - t0, iters);
    }

    XTime_GetTime(&t0);
    for (unsigned i = 0U; i < iters; ++i) {
        asm volatile("" : : "r"(feat_hw) : "memory");
        sink += (uint32_t)digit_classify(feat_hw, scores);
    }
    XTime_GetTime(&t1);
    t->head = ticks_to_us_x100(t1 - t0, iters);
    return CONV_OK;
}

int bench_digit(const conv_device *dev, unsigned lanes, unsigned iters)
{
    digit_times t;
    int rc;

    digit_upsample(digit_test_image, image);
    rc = measure(dev, lanes, iters, &t);
    if (rc != CONV_OK)
        return fail(dev, "bench digit", rc);
    if (count_matches() != 196U) {
        xil_printf("FAIL bench digit mismatch\r\n");
        return 1;
    }

    uint32_t fpga = (lanes == 4U) ? t.fpga_reuse : t.fpga;
    xil_printf("\r\n--- [C] Nhan dang 1 chu so (conv + lop tuyen tinh) ---\r\n");
    xil_printf("Linear head on ARM : "); print_us(t.head);
    xil_printf("CPU C + head       : "); print_us(t.cpu + t.head);
    xil_printf("CPU C opt + head   : "); print_us(t.cpu_opt + t.head);
    xil_printf("FPGA + head        : "); print_us(fpga + t.head);
    xil_printf("Speedup vs C       : "); print_ratio(ratio_x100(t.cpu + t.head, fpga + t.head));
    xil_printf("Speedup vs C opt   : "); print_ratio(ratio_x100(t.cpu_opt + t.head, fpga + t.head));
    return 0;
}

/* ==================== [4] GIAO THUC UART VOI PC ====================
 *   PC -> Kit : 0xAA 0x55 cmd ...      (gui 'q' luc ranh de ve menu)
 *   CMD_PING  : Kit tra 0x55 0xAA + 10 byte
 *               cmd, status, lanes, opt, pl_mhz(u16), timer_hz(u32)
 *   CMD_INFER : cmd, iters(u16), image(256), xor        -> tong 262 byte ca dong bo
 *               Kit tra 0x55 0xAA + 265 byte + xor      -> tong 268 byte
 *               cmd, status, lanes, digit, matches,
 *               cycles, cpu, cpu_opt, fpga, fpga_reuse, head (u32, thoi gian la us*100),
 *               scores (10 x i32), features (196 byte)
 *   CMD_EXIT  : Kit tra 0x55 0xAA cmd 0 roi ve menu.
 * So nhieu byte gui theo thu tu byte thap truoc. xor tinh tu cmd den het du lieu.
 */
#define CMD_PING   0x01U
#define CMD_EXIT   0x03U
#define CMD_INFER  0x04U
#define REQ_BYTES  (1U + 2U + 256U)
#define RESP_BYTES (5U + 6U * 4U + 10U * 4U + 196U)
#define MAX_ITERS  2000U

static void put_u16(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
}

static void put_u32(uint8_t *p, uint32_t v)
{
    put_u16(p, v);
    put_u16(p + 2, v >> 16);
}

static uint8_t xor_sum(const uint8_t *buf, unsigned n)
{
    uint8_t x = 0U;
    while (n--)
        x ^= *buf++;
    return x;
}

/* Gui 0x55 0xAA, du lieu, va byte kiem tra neu can. */
static void send_frame(const uint8_t *buf, unsigned n, int with_xor)
{
    outbyte((char)0x55);
    outbyte((char)0xAA);
    for (unsigned i = 0U; i < n; ++i)
        outbyte((char)buf[i]);
    if (with_xor)
        outbyte((char)xor_sum(buf, n));
}

/* Cho cap 0xAA 0x55. Tra ve 0 neu nguoi dung bam 'q'. */
static int wait_sync(void)
{
    uint8_t prev = 0U;
    for (;;) {
        uint8_t b = (uint8_t)inbyte();
        if (prev == 0xAAU && b == 0x55U)
            return 1;
        if (prev != 0xAAU && (b == 'q' || b == 'Q'))
            return 0;
        prev = b;
    }
}

static void reply_ping(unsigned lanes)
{
    uint8_t r[10] = {CMD_PING, 0U, (uint8_t)lanes, 0U};
#ifdef __OPTIMIZE__
    r[3] = 1U;
#endif
    put_u16(r + 4, PL_CLK_MHZ);
    put_u32(r + 6, (uint32_t)COUNTS_PER_SECOND);
    send_frame(r, sizeof(r), 0);
}

static void reply_infer(const conv_device *dev, unsigned lanes)
{
    static uint8_t req[REQ_BYTES];
    static uint8_t resp[RESP_BYTES];
    int32_t scores[10] = {0};
    digit_times t = {0};
    unsigned iters;
    int rc, digit = 0;

    req[0] = CMD_INFER;
    for (unsigned i = 1U; i < REQ_BYTES; ++i)
        req[i] = (uint8_t)inbyte();
    if ((uint8_t)inbyte() != xor_sum(req, REQ_BYTES)) {
        const uint8_t bad[2] = {CMD_INFER, 0xFEU};
        send_frame(bad, 2U, 0);
        return;
    }

    iters = (unsigned)req[1] | ((unsigned)req[2] << 8);
    if (iters == 0U)
        iters = 1U;
    if (iters > MAX_ITERS)
        iters = MAX_ITERS;
    for (unsigned i = 0U; i < 256U; ++i)
        image[i] = (int8_t)req[3U + i];

    rc = measure(dev, lanes, iters, &t);
    if (rc == CONV_OK)
        digit = digit_classify(feat_hw, scores);
    else if (rc == CONV_TIMEOUT)
        (void)conv_abort(dev);

    resp[0] = CMD_INFER;
    resp[1] = (uint8_t)(-rc);
    resp[2] = (uint8_t)lanes;
    resp[3] = (uint8_t)digit;
    resp[4] = (uint8_t)((rc == CONV_OK) ? count_matches() : 0U);
    put_u32(resp + 5, t.cycles);
    put_u32(resp + 9, t.cpu);
    put_u32(resp + 13, t.cpu_opt);
    put_u32(resp + 17, t.fpga);
    put_u32(resp + 21, t.fpga_reuse);
    put_u32(resp + 25, t.head);
    for (unsigned i = 0U; i < 10U; ++i)
        put_u32(resp + 29U + 4U * i, (uint32_t)scores[i]);
    for (unsigned i = 0U; i < 196U; ++i)
        resp[69U + i] = feat_hw[i];
    send_frame(resp, RESP_BYTES, 1);
}

void run_uart_bridge(const conv_device *dev, unsigned lanes)
{
    while (wait_sync()) {
        uint8_t cmd = (uint8_t)inbyte();
        if (cmd == CMD_PING) {
            reply_ping(lanes);
        } else if (cmd == CMD_INFER) {
            reply_infer(dev, lanes);
        } else if (cmd == CMD_EXIT) {
            const uint8_t ack[2] = {CMD_EXIT, 0U};
            send_frame(ack, 2U, 0);
            return;
        }
    }
}
