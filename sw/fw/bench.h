/* Ham phu tro do thoi gian bang Global Timer. Chi dung so nguyen, khong dung float. */
#ifndef BENCH_H
#define BENCH_H

#include "xil_printf.h"
#include "xtime_l.h"
#include <stdint.h>

/* Doi so tick sang micro-giay * 100 (2 chu so thap phan), chia trung binh theo so luot. */
static inline uint32_t ticks_to_us_x100(XTime ticks, unsigned iters)
{
    uint64_t denom = (uint64_t)COUNTS_PER_SECOND * (uint64_t)iters;
    if (denom == 0ULL)
        return 0U;
    return (uint32_t)(((uint64_t)ticks * 100000000ULL + denom / 2ULL) / denom);
}

/* Ti so num/den * 100. */
static inline uint32_t ratio_x100(uint64_t num, uint64_t den)
{
    if (den == 0ULL)
        return 0U;
    return (uint32_t)((num * 100ULL + den / 2ULL) / den);
}

static inline void print_us(uint32_t us_x100)
{
    xil_printf("%u.%02u us\r\n", (unsigned)(us_x100 / 100U), (unsigned)(us_x100 % 100U));
}

static inline void print_ratio(uint32_t rx100)
{
    xil_printf("%u.%02ux\r\n", (unsigned)(rx100 / 100U), (unsigned)(rx100 % 100U));
}

#endif /* BENCH_H */
