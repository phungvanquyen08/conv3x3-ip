#ifndef CONV3X3_H
#define CONV3X3_H
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif

/* One owner per IP. The caller supplies ordered, uncached 32-bit accesses.
 * Callbacks use absolute byte addresses and return zero on success.
 * The driver never dereferences a physical address. No global instance.
 *
 * Reset contract:
 * - Keep the IP out of reset from conv_load_frame() until completion of
 *   conv_filter(), conv_four(), or conv_four_reuse().
 * - Any IP reset clears coefficients (weights, bias, shift), STATUS, and CYCLES,
 *   invalidates conv_four_reuse(), and requires reloading frame and coefficients.
 * - A trailing STATUS check before result publication catches late resets after
 *   DONE; if a system allows resetting the IP independently of the CPU, add
 *   reset-event coordination in the system integration layer before START.
 */
typedef struct {
    void *context;
    uintptr_t base;
    int (*read32)(void *context, uintptr_t address, uint32_t *word);
    int (*write32)(void *context, uintptr_t address, uint32_t word);
} conv_device;

enum { CONV_OK=0, CONV_INVALID=-1, CONV_BUSY=-2, CONV_TIMEOUT=-3, CONV_ID_ERROR=-4,
       CONV_UNSUPPORTED=-5, CONV_RESET=-6, CONV_IO=-7 };
enum { CONV_PIXELS=256, CONV_TAPS=9, CONV_OUTPUTS=49, CONV_WINDOW_BYTES=4096 };

int conv_probe(const conv_device *dev, unsigned *lanes);
int conv_abort(const conv_device *dev);
int conv_load_frame(const conv_device *dev, const int8_t image[256]);
/* poll_limit is a number of status reads per START. cycles may be NULL.
 * Result and cycle buffers are changed only on success. After TIMEOUT,
 * abort before retrying. After IO errors verify the device and reload state. */
int conv_filter(const conv_device *dev, const int8_t weights[9], int32_t bias,
                unsigned shift, uint8_t output[49], uint32_t *cycles, unsigned poll_limit);
/* Optional four-filter helper. Layout = 4*(row*7+column)+kernel. */
int conv_four(const conv_device *dev, const int8_t weights[36], const int32_t bias[4],
              const uint8_t shifts[4], uint8_t output[196], uint32_t *cycles,
              unsigned poll_limit);
/* Requires 4 lanes and a successful conv_four with unchanged coefficients
 * since the last reset. Reload after any external coefficient change. */
int conv_four_reuse(const conv_device *dev, uint8_t output[196], uint32_t *cycles, unsigned poll_limit);
#ifdef __cplusplus
}
#endif
#endif
