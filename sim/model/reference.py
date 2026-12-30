"""Functional integer oracle. Arrays use row-major order and signed arithmetic."""
import numpy as np
from numpy.lib.stride_tricks import sliding_window_view


def infer(image, kernel, bias, shift):
    windows = sliding_window_view(np.asarray(image, dtype=np.int64), (3, 3))
    acc = (windows * np.asarray(kernel, dtype=np.int64)).sum(axis=(-1, -2))
    positive = np.maximum(acc + int(bias), 0)
    half = (1 << (shift - 1)) if shift else 0
    quant = np.minimum((positive + half) >> shift, 127)
    pool = quant.reshape(7, 2, 7, 2).max(axis=(1, 3))
    return acc, quant, pool
