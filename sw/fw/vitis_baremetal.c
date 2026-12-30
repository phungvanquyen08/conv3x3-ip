/* Reference board integration adapter for Xilinx Vitis / Standalone BSP.
 * Copy into your Vitis application project (with xil_io.h and xparameters.h in
 * your application caller), pass XPAR_*_BASEADDR explicitly from your caller,
 * and keep drivers/conv3x3.c unmodified.
 *
 * Note: Xil_In32 returns uint32_t data and Xil_Out32 returns void; neither
 * returns a bus status code, so AXI SLVERR bus-fault detection relies on CPU
 * bus-exception setup rather than CONV_IO from callbacks.
 */
#include "vitis_baremetal.h"
#include "xil_io.h"

#include <stddef.h>
#include <stdint.h>

static int vitis_read32(void *context, uintptr_t address, uint32_t *word)
{
    (void)context;
    if (!word) return -1;
    *word = Xil_In32((UINTPTR)address);
    return 0;
}

static int vitis_write32(void *context, uintptr_t address, uint32_t word)
{
    (void)context;
    Xil_Out32((UINTPTR)address, word);
    return 0;
}

int conv3x3_vitis_init(conv_device *dev, uintptr_t base_addr)
{
    if (!dev || base_addr == 0U || (base_addr & 3U) != 0U ||
        base_addr > UINTPTR_MAX - (CONV_WINDOW_BYTES - 1U)) {
        return CONV_INVALID;
    }
    dev->context = NULL;
    dev->base    = base_addr;
    dev->read32  = vitis_read32;
    dev->write32 = vitis_write32;
    return CONV_OK;
}

int conv3x3_vitis_run(uintptr_t base_addr,
                      const int8_t image[CONV_PIXELS],
                      const int8_t weights[4 * CONV_TAPS],
                      const int32_t bias[4],
                      const uint8_t shifts[4],
                      uint8_t output[4 * CONV_OUTPUTS],
                      uint32_t *cycles)
{
    conv_device dev;
    unsigned lanes = 0;
    int rc = conv3x3_vitis_init(&dev, base_addr);
    if (rc != CONV_OK) return rc;

    rc = conv_probe(&dev, &lanes);
    if (rc != CONV_OK) return rc;

    rc = conv_load_frame(&dev, image);
    if (rc != CONV_OK) return rc;

    rc = conv_four(&dev, weights, bias, shifts, output, cycles, 100000U);
    if (rc == CONV_TIMEOUT) {
        int abort_rc = conv_abort(&dev);
        if (abort_rc != CONV_OK) return abort_rc;
    }
    return rc;
}
