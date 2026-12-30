"""Ket noi UART voi firmware conv3x3 (menu [4]) va mo hinh doi chieu tren PC.

Dung chung cho digit_demo.py (giao dien ve chu so) va eval_360.py (chay ca tap kiem thu).
Khung ban tin mo ta trong digit_cnn.c.
"""
from __future__ import annotations

import struct
import time
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from numpy.lib.stride_tricks import sliding_window_view

try:
    import serial
except ImportError as exc:
    raise SystemExit("Thieu pyserial. Cai bang: pip install pyserial") from exc

CMD_PING, CMD_EXIT, CMD_INFER = 0x01, 0x03, 0x04
MODEL_PATH = Path(__file__).resolve().parents[2] / "sim" / "model" / "trained.npz"


def xor_sum(data: bytes) -> int:
    x = 0
    for b in data:
        x ^= b
    return x


class PcModel:
    """Tinh lai bang so nguyen tren PC de doi chieu voi ket qua cua kit."""

    def __init__(self, path: Path = MODEL_PATH) -> None:
        d = np.load(path)
        self.kernel = d["kernel"].astype(np.int64)
        self.bias = d["bias"].astype(np.int64)
        self.shift = d["shift"].astype(int)
        self.head = d["head"].astype(np.int64)
        self.offset = d["offset"].astype(np.int64)

    def features(self, img16: np.ndarray) -> np.ndarray:
        win = sliding_window_view(np.asarray(img16, dtype=np.int64).reshape(16, 16), (3, 3))
        maps = []
        for k in range(4):
            s = int(self.shift[k])
            pos = np.maximum((win * self.kernel[k]).sum(axis=(-1, -2)) + self.bias[k], 0)
            q = np.minimum((pos + ((1 << (s - 1)) if s else 0)) >> s, 127)
            maps.append(q.reshape(7, 2, 7, 2).max(axis=(1, 3)))
        return np.stack(maps, axis=-1).reshape(196).astype(np.uint8)

    def classify(self, feat: np.ndarray) -> tuple[int, np.ndarray]:
        scores = feat.astype(np.int64) @ self.head + self.offset
        return int(scores.argmax()), scores


@dataclass
class KitInfo:
    lanes: int
    optimized: bool
    pl_mhz: int
    timer_hz: int


@dataclass
class KitResult:
    lanes: int
    digit: int            # chu so do ARM tren kit ket luan
    matches: int          # so dac trung FPGA trung voi C tren ARM (0..196)
    cycles: int
    cpu_us: float         # C viet thang
    cpu_opt_us: float     # C toi uu
    fpga_us: float        # nap anh + he so + chay + doc
    fpga_reuse_us: float  # he so da nap san; 0 neu 1 lane
    head_us: float        # lop tuyen tinh tren ARM
    scores: np.ndarray
    features: np.ndarray


class FpgaClient:
    def __init__(self) -> None:
        self.ser = None
        self.info: KitInfo | None = None

    @property
    def connected(self) -> bool:
        return self.ser is not None and self.ser.is_open

    def _read(self, n: int, timeout: float) -> bytes:
        end = time.monotonic() + timeout
        buf = bytearray()
        while len(buf) < n:
            if time.monotonic() > end:
                raise TimeoutError(f"UART: can {n} byte, moi nhan {len(buf)}")
            buf += self.ser.read(n - len(buf))
        return bytes(buf)

    def _wait_sync(self, timeout: float) -> None:
        end = time.monotonic() + timeout
        prev = 0
        while time.monotonic() < end:
            b = self.ser.read(1)
            if not b:
                continue
            if prev == 0x55 and b[0] == 0xAA:
                return
            prev = b[0]
        raise TimeoutError("UART: khong thay byte dong bo 0x55 0xAA tu kit")

    def _ping(self, timeout: float) -> KitInfo:
        self.ser.reset_input_buffer()
        self.ser.write(bytes([0xAA, 0x55, CMD_PING]))
        self.ser.flush()
        self._wait_sync(timeout)
        cmd, status, lanes, opt, mhz, hz = struct.unpack("<BBBBHI", self._read(10, timeout))
        if cmd != CMD_PING or status != 0:
            raise RuntimeError(f"PING loi: cmd={cmd:#x} status={status}")
        return KitInfo(lanes, bool(opt), mhz, hz)

    def connect(self, port: str, baud: int = 115200) -> KitInfo:
        self.disconnect()
        self.ser = serial.Serial(port=port, baudrate=baud, timeout=0.25, write_timeout=2.0)
        try:
            try:
                self.info = self._ping(0.5)
            except TimeoutError:          # kit dang o menu: gui phim '4' de vao UART Bridge
                self.ser.write(b"4")
                self.ser.flush()
                time.sleep(0.15)
                self.info = self._ping(1.5)
            return self.info
        except Exception:
            self.disconnect()
            raise

    def infer(self, img16: np.ndarray, iters: int = 1, timeout: float = 10.0) -> KitResult:
        if not self.connected:
            raise RuntimeError("Chua ket noi kit")
        body = struct.pack("<BH", CMD_INFER, iters) + np.asarray(img16, dtype=np.int8).tobytes()
        assert len(body) == 259
        self.ser.reset_input_buffer()
        self.ser.write(bytes([0xAA, 0x55]) + body + bytes([xor_sum(body)]))
        self.ser.flush()
        self._wait_sync(timeout)
        first = self._read(2, timeout)
        if first[1] == 0xFE:
            raise RuntimeError("Kit bao sai checksum cua anh gui xuong")
        raw = first + self._read(264, timeout)
        data = raw[:265]
        if xor_sum(data) != raw[265]:
            raise RuntimeError("Sai checksum cua ket qua gui len")
        cmd, status, lanes, digit, matches, cycles, *t = struct.unpack("<5B6I", data[:29])
        if cmd != CMD_INFER or status != 0:
            raise RuntimeError(f"Kit bao loi IP, ma = {-status}")
        return KitResult(lanes, digit, matches, cycles, *(x / 100.0 for x in t),
                         scores=np.frombuffer(data[29:69], dtype="<i4").copy(),
                         features=np.frombuffer(data[69:], dtype=np.uint8).copy())

    def disconnect(self) -> None:
        if self.connected:
            try:
                self.ser.write(bytes([0xAA, 0x55, CMD_EXIT]))
                self.ser.flush()
                time.sleep(0.05)
            except Exception:
                pass
            self.ser.close()
        self.ser = None
        self.info = None
