#ifndef CONV_TESTS_H
#define CONV_TESTS_H

#include "conv3x3.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Cac bai kiem thu va do hieu nang IP Conv3x3 tren EBAZ4205.
 * Tra ve 0 neu PASS, khac 0 neu FAIL.
 */
int test_identity(const conv_device *dev, unsigned lanes);
int test_four_filters(const conv_device *dev, unsigned lanes);
int test_benchmark(const conv_device *dev, unsigned lanes);

#ifdef __cplusplus
}
#endif

#endif /* CONV_TESTS_H */
