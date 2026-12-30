/* Conv3x3 v3.1.1 - Vitis 2022.2, EBAZ4205
 * Tong hop cac bai kiem thu va do hieu nang CPU vs FPGA (XTime_GetTime).
 * Khong dung float / %f / %llu de giu kich thuoc nho gon trong OCM 192 KB.
 */
#include "conv_tests.h"
#include "bench.h"
#include "conv_sw.h"
#include "digit_cnn.h"
#include <stdint.h>

#define CONV_POLL_LIMIT  100000U
#define CONV_PL_CLK_MHZ  100U
#define BENCH_ITERS      500U
#define FILTERS          4

static int8_t image[CONV_PIXELS];
static uint8_t hw[FILTERS * CONV_OUTPUTS];
static uint8_t cpu_out[FILTERS * CONV_OUTPUTS];
static uint8_t opt_out[FILTERS * CONV_OUTPUTS];
static volatile uint32_t bench_sink = 0U;

static const int8_t identity_kernel[CONV_TAPS] = {
    0, 0, 0,
    0, 1, 0,
    0, 0, 0
};

static const char *const filter_names[FILTERS] = {
    "Identity", "Sobel X", "Sobel Y", "Gaussian"
};

static const int8_t filter_weights[FILTERS * CONV_TAPS] = {
     0, 0, 0,    0, 1, 0,    0, 0, 0,  /* Identity */
    -1, 0, 1,   -2, 0, 2,   -1, 0, 1,  /* Sobel X */
    -1,-2,-1,    0, 0, 0,    1, 2, 1,  /* Sobel Y */
     1, 2, 1,    2, 4, 2,    1, 2, 1   /* Gaussian */
};

/* Sobel chia 2. Gaussian co tong trong so 16, bu nen -8 bang 8*16. */
static const int32_t filter_bias[FILTERS] = {0, 0, 0, 128};
static const uint8_t filter_shifts[FILTERS] = {0, 1, 1, 4};

static int handle_fpga_err(const conv_device *dev, const char *stage, int rc)
{
    xil_printf("FAIL %s rc=%d\r\n", stage, rc);
    if (rc == CONV_TIMEOUT)
        xil_printf("Abort rc=%d\r\n", conv_abort(dev));
    return 1;
}

static void make_ramp_image(void)
{
    for (int r = 0; r < 16; ++r)
        for (int c = 0; c < 16; ++c)
            image[16 * r + c] = (int8_t)(4 * r + c);
}

static void make_l_image(void)
{
    /* Anh INT8 chu L, nen am -8 de kiem tra ReLU. */
    for (int r = 0; r < 16; ++r) {
        for (int c = 0; c < 16; ++c) {
            int vertical = (r >= 3 && r <= 12 && c >= 3 && c <= 5);
            int horizontal = (r >= 10 && r <= 12 && c >= 3 && c <= 12);
            image[16 * r + c] = (int8_t)((vertical || horizontal) ? (85 + r + c) : -8);
        }
    }
}

static void print_pair(int left, int right)
{
    xil_printf("\r\n%s", filter_names[left]);
    int width = 0;
    while (filter_names[left][width])
        ++width;
    for (; width < 32; ++width)
        xil_printf(" ");
    xil_printf("%s\r\n", filter_names[right]);

    for (int r = 0; r < 7; ++r) {
        for (int side = 0; side < 2; ++side) {
            int k = side ? right : left;
            for (int c = 0; c < 7; ++c)
                xil_printf("%3d ", (int)hw[4 * (7 * r + c) + k]);
            if (!side)
                xil_printf("    ");
        }
        xil_printf("\r\n");
    }
}

/* Bai 1: Identity 16x16 (4r+c) -> 7x7, chay duoc tren ca LANES=1 va LANES=4. */
int test_identity(const conv_device *dev, unsigned lanes)
{
    uint32_t cycles = 0U;
    int errors = 0;

    xil_printf("\r\n=== [1] TEST IDENTITY (LANES=%u) ===\r\n", lanes);
    make_ramp_image();

    int rc = conv_load_frame(dev, image);
    if (rc != CONV_OK)
        return handle_fpga_err(dev, "load", rc);

    rc = conv_filter(dev, identity_kernel, 0, 0, hw, &cycles, CONV_POLL_LIMIT);
    if (rc != CONV_OK)
        return handle_fpga_err(dev, "filter", rc);

    xil_printf("FPGA output 7x7:\r\n");
    for (int i = 0; i < CONV_OUTPUTS; ++i) {
        xil_printf("%3d ", (int)hw[i]);
        if (i % 7 == 6)
            xil_printf("\r\n");
    }

    conv_sw_one(image, identity_kernel, 0, 0, cpu_out);
    for (int i = 0; i < CONV_OUTPUTS; ++i) {
        if (hw[i] != cpu_out[i]) {
            if (errors == 0)
                xil_printf("Mismatch [%d,%d] FPGA=%d CPU=%d\r\n",
                           i / 7, i % 7, (int)hw[i], (int)cpu_out[i]);
            ++errors;
        }
    }

    xil_printf("Matches = %d/49 | cycles = %u (expected 263)\r\n",
               CONV_OUTPUTS - errors, (unsigned)cycles);

    if (errors || cycles != 263U) {
        xil_printf("FAIL Conv3x3 identity 16x16 -> 7x7\r\n");
        return 1;
    }

    xil_printf("PASS Conv3x3 identity 16x16 -> 7x7\r\n");
    return 0;
}

/* Bai 2: 4 bo loc (Identity, Sobel X, Sobel Y, Gaussian) tren anh chu L. */
int test_four_filters(const conv_device *dev, unsigned lanes)
{
    uint32_t cycles = 0U;
    int total = 0;

    xil_printf("\r\n=== [2] TEST 4 FILTERS (LANES=%u) ===\r\n", lanes);
    xil_printf("L image 16x16 (bg=-8) -> 4 maps 7x7\r\n");
    make_l_image();

    int rc = conv_load_frame(dev, image);
    if (rc != CONV_OK)
        return handle_fpga_err(dev, "load", rc);

    rc = conv_four(dev, filter_weights, filter_bias, filter_shifts, hw, &cycles, CONV_POLL_LIMIT);
    if (rc != CONV_OK)
        return handle_fpga_err(dev, "conv_four", rc);

    print_pair(0, 3);
    print_pair(1, 2);

    conv_sw_four(image, filter_weights, filter_bias, filter_shifts, cpu_out);
    xil_printf("\r\nFPGA vs CPU\r\n");
    for (int k = 0; k < FILTERS; ++k) {
        int errors = 0;
        for (int i = 0; i < CONV_OUTPUTS; ++i) {
            int actual = hw[4 * i + k];
            int ref = cpu_out[4 * i + k];
            if (actual == ref)
                continue;
            if (errors == 0)
                xil_printf("%s mismatch [%d,%d] FPGA=%d CPU=%d\r\n",
                           filter_names[k], i / 7, i % 7, actual, ref);
            ++errors;
        }
        int matches = CONV_OUTPUTS - errors;
        xil_printf("%-10s %d/49\r\n", filter_names[k], matches);
        total += matches;
    }

    uint32_t expected = (lanes == 1U) ? (4U * 263U) : 263U;
    xil_printf("Matches = %d/196 | IP cycles = %u (expected %u)\r\n",
               total, (unsigned)cycles, (unsigned)expected);

    if (total != FILTERS * CONV_OUTPUTS || cycles != expected) {
        xil_printf("FAIL Conv3x3 four filters\r\n");
        return 1;
    }

    xil_printf("PASS Conv3x3 four filters\r\n");
    return 0;
}

/* Bai 3: Do hieu nang CPU vs FPGA bang Zynq Global Timer (XTime_GetTime). */
int test_benchmark(const conv_device *dev, unsigned lanes)
{
    XTime t0, t1;
    uint32_t cycles_1 = 0U, cycles_4 = 0U, cycles_r = 0U;
    int rc;

    xil_printf("\r\n=== [3] BENCHMARK CPU vs FPGA (LANES=%u) ===\r\n", lanes);
    xil_printf("Iterations : %u | Global Timer = %u Hz | PL = %u MHz\r\n",
               (unsigned)BENCH_ITERS, (unsigned)COUNTS_PER_SECOND, (unsigned)CONV_PL_CLK_MHZ);
#ifdef __OPTIMIZE__
    xil_printf("Compiler   : Optimized (-O2/Release)\r\n");
#else
    xil_printf("Compiler   : -O0 (Debug)\r\n");
#endif

    make_l_image();

    /* Warm-up va kiem tra khop 196/196 truoc khi bam gio. */
    conv_sw_four(image, filter_weights, filter_bias, filter_shifts, cpu_out);
    rc = conv_load_frame(dev, image);
    if (rc != CONV_OK)
        return handle_fpga_err(dev, "warmup load", rc);
    rc = conv_four(dev, filter_weights, filter_bias, filter_shifts, hw, &cycles_4, CONV_POLL_LIMIT);
    if (rc != CONV_OK)
        return handle_fpga_err(dev, "warmup conv_four", rc);

    conv_sw_opt_four(image, filter_weights, filter_bias, filter_shifts, opt_out);
    for (int i = 0; i < FILTERS * CONV_OUTPUTS; ++i) {
        if (opt_out[i] != cpu_out[i]) {
            xil_printf("FAIL optimized C mismatch at index %d\r\n", i);
            return 1;
        }
        if (hw[i] != cpu_out[i]) {
            xil_printf("FAIL warmup mismatch at index %d (FPGA=%d CPU=%d)\r\n",
                       i, (int)hw[i], (int)cpu_out[i]);
            return 1;
        }
    }

    /* ---------------- Phan A: 1 Filter (Gaussian) ---------------- */
    const int8_t *gauss_w = filter_weights + 3 * CONV_TAPS;
    int32_t gauss_b = filter_bias[3];
    uint8_t gauss_s = filter_shifts[3];

    XTime_GetTime(&t0);
    for (unsigned it = 0U; it < BENCH_ITERS; ++it) {
        asm volatile("" : : "r"(image) : "memory");
        conv_sw_one(image, gauss_w, gauss_b, gauss_s, cpu_out);
        bench_sink += cpu_out[0];
    }
    XTime_GetTime(&t1);
    XTime t_cpu_1 = t1 - t0;

    XTime_GetTime(&t0);
    for (unsigned it = 0U; it < BENCH_ITERS; ++it) {
        asm volatile("" : : "r"(image) : "memory");
        conv_sw_opt_one(image, gauss_w, gauss_b, gauss_s, cpu_out);
        bench_sink += cpu_out[0];
    }
    XTime_GetTime(&t1);
    XTime t_opt_1 = t1 - t0;

    /* Anh da nam san trong IP: chi do conv_filter() (cau hinh + start + poll + doc). */
    XTime_GetTime(&t0);
    for (unsigned it = 0U; it < BENCH_ITERS; ++it) {
        rc = conv_filter(dev, gauss_w, gauss_b, gauss_s, hw, &cycles_1, CONV_POLL_LIMIT);
        if (rc != CONV_OK)
            return handle_fpga_err(dev, "bench filter", rc);
    }
    XTime_GetTime(&t1);
    XTime t_fpga_run_1 = t1 - t0;

    /* Toan trinh AXI4-Lite: nap anh + conv_filter(). */
    XTime_GetTime(&t0);
    for (unsigned it = 0U; it < BENCH_ITERS; ++it) {
        rc = conv_load_frame(dev, image);
        if (rc != CONV_OK)
            return handle_fpga_err(dev, "bench load1", rc);
        rc = conv_filter(dev, gauss_w, gauss_b, gauss_s, hw, &cycles_1, CONV_POLL_LIMIT);
        if (rc != CONV_OK)
            return handle_fpga_err(dev, "bench filter tot", rc);
    }
    XTime_GetTime(&t1);
    XTime t_fpga_tot_1 = t1 - t0;

    uint32_t cpu_1_us     = ticks_to_us_x100(t_cpu_1, BENCH_ITERS);
    uint32_t opt_1_us     = ticks_to_us_x100(t_opt_1, BENCH_ITERS);
    uint32_t ip_core_1_us = (cycles_1 * 100U) / CONV_PL_CLK_MHZ;
    uint32_t run_1_us     = ticks_to_us_x100(t_fpga_run_1, BENCH_ITERS);
    uint32_t tot_1_us     = ticks_to_us_x100(t_fpga_tot_1, BENCH_ITERS);

    xil_printf("\r\n--- [A] 1 Filter (Gaussian, 16x16 -> 7x7) ---\r\n");
    xil_printf("CPU (ARM A9)       : "); print_us(cpu_1_us);
    xil_printf("CPU optimized C    : "); print_us(opt_1_us);
    xil_printf("IP core (%u cyc)  : ", (unsigned)cycles_1); print_us(ip_core_1_us);
    xil_printf("FPGA run (no load) : "); print_us(run_1_us);
    xil_printf("FPGA total (AXI)   : "); print_us(tot_1_us);
    xil_printf("Speedup CPU/IPcore : "); print_ratio(ratio_x100(cpu_1_us, ip_core_1_us));
    xil_printf("Speedup CPU/Total  : "); print_ratio(ratio_x100(cpu_1_us, tot_1_us));
    xil_printf("Speedup OPT/Total  : "); print_ratio(ratio_x100(opt_1_us, tot_1_us));

    /* ---------------- Phan B: 4 Filters ---------------- */
    XTime_GetTime(&t0);
    for (unsigned it = 0U; it < BENCH_ITERS; ++it) {
        asm volatile("" : : "r"(image) : "memory");
        conv_sw_four(image, filter_weights, filter_bias, filter_shifts, cpu_out);
        bench_sink += cpu_out[0];
    }
    XTime_GetTime(&t1);
    XTime t_cpu_4 = t1 - t0;

    XTime_GetTime(&t0);
    for (unsigned it = 0U; it < BENCH_ITERS; ++it) {
        asm volatile("" : : "r"(image) : "memory");
        conv_sw_opt_four(image, filter_weights, filter_bias, filter_shifts, cpu_out);
        bench_sink += cpu_out[0];
    }
    XTime_GetTime(&t1);
    XTime t_opt_4 = t1 - t0;

    /* Anh da nam san trong IP: chi do conv_four(). */
    XTime_GetTime(&t0);
    for (unsigned it = 0U; it < BENCH_ITERS; ++it) {
        rc = conv_four(dev, filter_weights, filter_bias, filter_shifts, hw, &cycles_4, CONV_POLL_LIMIT);
        if (rc != CONV_OK)
            return handle_fpga_err(dev, "bench conv_four", rc);
    }
    XTime_GetTime(&t1);
    XTime t_fpga_run_4 = t1 - t0;

    /* Toan trinh AXI4-Lite: nap anh + conv_four(). */
    XTime_GetTime(&t0);
    for (unsigned it = 0U; it < BENCH_ITERS; ++it) {
        rc = conv_load_frame(dev, image);
        if (rc != CONV_OK)
            return handle_fpga_err(dev, "bench load4", rc);
        rc = conv_four(dev, filter_weights, filter_bias, filter_shifts, hw, &cycles_4, CONV_POLL_LIMIT);
        if (rc != CONV_OK)
            return handle_fpga_err(dev, "bench conv_four tot", rc);
    }
    XTime_GetTime(&t1);
    XTime t_fpga_tot_4 = t1 - t0;

    uint32_t cpu_4_us     = ticks_to_us_x100(t_cpu_4, BENCH_ITERS);
    uint32_t opt_4_us     = ticks_to_us_x100(t_opt_4, BENCH_ITERS);
    uint32_t ip_core_4_us = (cycles_4 * 100U) / CONV_PL_CLK_MHZ;
    uint32_t run_4_us     = ticks_to_us_x100(t_fpga_run_4, BENCH_ITERS);
    uint32_t tot_4_us     = ticks_to_us_x100(t_fpga_tot_4, BENCH_ITERS);

    xil_printf("\r\n--- [B] 4 Filters (16x16 -> 4x7x7) ---\r\n");
    xil_printf("CPU (ARM A9)       : "); print_us(cpu_4_us);
    xil_printf("CPU optimized C    : "); print_us(opt_4_us);
    xil_printf("IP core (%u cyc) : ", (unsigned)cycles_4); print_us(ip_core_4_us);
    xil_printf("FPGA run (no load) : "); print_us(run_4_us);
    xil_printf("FPGA total (AXI)   : "); print_us(tot_4_us);
    xil_printf("Speedup CPU/IPcore : "); print_ratio(ratio_x100(cpu_4_us, ip_core_4_us));
    xil_printf("Speedup CPU/Total  : "); print_ratio(ratio_x100(cpu_4_us, tot_4_us));
    xil_printf("Speedup OPT/Total  : "); print_ratio(ratio_x100(opt_4_us, tot_4_us));

    if (lanes == 4U) {
        /* Weights da nap san sau conv_four() o tren: chi nap lai anh va goi reuse. */
        XTime_GetTime(&t0);
        for (unsigned it = 0U; it < BENCH_ITERS; ++it) {
            rc = conv_load_frame(dev, image);
            if (rc != CONV_OK)
                return handle_fpga_err(dev, "bench load reuse", rc);
            rc = conv_four_reuse(dev, hw, &cycles_r, CONV_POLL_LIMIT);
            if (rc != CONV_OK)
                return handle_fpga_err(dev, "bench conv_four_reuse", rc);
        }
        XTime_GetTime(&t1);
        uint32_t reuse_4_us = ticks_to_us_x100(t1 - t0, BENCH_ITERS);
        if (cycles_r != 263U) {
            xil_printf("FAIL reuse cycles = %u\r\n", (unsigned)cycles_r);
            return 1;
        }
        xil_printf("FPGA reuse (AXI)   : "); print_us(reuse_4_us);
        xil_printf("Speedup CPU/Reuse  : "); print_ratio(ratio_x100(cpu_4_us, reuse_4_us));
        xil_printf("Speedup OPT/Reuse  : "); print_ratio(ratio_x100(opt_4_us, reuse_4_us));
    }

    if (bench_digit(dev, lanes, BENCH_ITERS) != 0)
        return 1;

    xil_printf("\r\nPASS Benchmark\r\n");
    return 0;
}
