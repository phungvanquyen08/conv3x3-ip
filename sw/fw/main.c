/* Conv3x3 v3.1.1 - Vitis 2022.2, EBAZ4205
 * Menu 1 phim tren Serial Terminal (115200 bps) de chon bai test/benchmark.
 */
#include "platform.h"
#include "xparameters.h"
#include "xil_printf.h"
#include "vitis_baremetal.h"
#include "conv_tests.h"
#include "digit_cnn.h"

#ifdef XPAR_CONV3X3_IP_0_BASEADDR
#define BASE XPAR_CONV3X3_IP_0_BASEADDR
#else
#define BASE XPAR_CONV3X3_AXI_0_BASEADDR
#endif

static void print_menu(unsigned lanes)
{
    xil_printf("\r\n================ CONV3X3 MENU (LANES=%u) ================\r\n", lanes);
    xil_printf("  [1] Test Identity      (16x16 ramp  -> 7x7, 49/49)\r\n");
    xil_printf("  [2] Test 4 Filters     (L image     -> 4x7x7, 196/196)\r\n");
    xil_printf("  [3] Benchmark          (CPU ARM A9 vs FPGA, XTime)\r\n");
    xil_printf("  [4] UART Bridge        (Ket noi app Python tren PC)\r\n");
    xil_printf("  [5] Digit CNN          (360 anh, ARM tu phan loai)\r\n");
    xil_printf("  [a] Chay tat ca        (1 -> 2 -> 3 -> 5)\r\n");
    xil_printf("  [m] Hien lai menu\r\n");
    xil_printf("=========================================================\r\n");
}

int main(void)
{
    conv_device dev;
    unsigned lanes = 0U;

    init_platform();

    xil_printf("\r\nConv3x3 | AXI base = 0x%08x\r\n", (unsigned)BASE);
    int rc = conv3x3_vitis_init(&dev, BASE);
    if (rc == CONV_OK)
        rc = conv_probe(&dev, &lanes);

    if (rc != CONV_OK) {
        xil_printf("FAIL init/probe rc=%d\r\n", rc);
        cleanup_platform();
        return 1;
    }

    xil_printf("IP ID OK | LANES = %u\r\n", lanes);
    print_menu(lanes);
    xil_printf("\r\nSelect> ");

    for (;;) {
        char cmd = inbyte();
        if (cmd == '\r' || cmd == '\n' || cmd == ' ' || cmd == '\t')
            continue;

        xil_printf("%c\r\n", cmd);

        switch (cmd) {
        case '1':
            (void)test_identity(&dev, lanes);
            break;
        case '2':
            (void)test_four_filters(&dev, lanes);
            break;
        case '3':
            (void)test_benchmark(&dev, lanes);
            break;
        case '4':
            xil_printf("UART Bridge active (gui 'q' de thoat)...\r\n");
            run_uart_bridge(&dev, lanes);
            print_menu(lanes);
            break;
        case '5':
            (void)test_digits(&dev, lanes);
            break;
        case 'a':
        case 'A': {
            int fails = 0;
            fails += (test_identity(&dev, lanes) != 0);
            fails += (test_four_filters(&dev, lanes) != 0);
            fails += (test_benchmark(&dev, lanes) != 0);
            fails += (test_digits(&dev, lanes) != 0);
            xil_printf("\r\nSUMMARY: %d/4 PASS\r\n", 4 - fails);
            break;
        }
        case 'm':
        case 'M':
        case '?':
            print_menu(lanes);
            break;
        default:
            xil_printf("Invalid key '%c' (nhap 1-5, a, hoac m)\r\n", cmd);
            break;
        }

        xil_printf("\r\nSelect> ");
    }

    cleanup_platform();
    return 0;
}
