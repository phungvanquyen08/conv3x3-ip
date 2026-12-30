"""Gui 360 anh kiem thu xuong kit qua UART, lay do chinh xac do tren kit.

    python eval_360.py --port COM3

Ghi ket_qua_360.csv (tung anh) va ket_qua_360.txt (tong hop) canh file nay.
Nhan dung chi nam tren PC; kit tu tra ve chu so ma ARM ket luan.
Dong Vitis Serial Terminal va digit_demo.py truoc khi chay.
"""
import argparse
import csv
import time
from pathlib import Path

import numpy as np
from sklearn.datasets import load_digits
from sklearn.model_selection import train_test_split

from fpga_link import FpgaClient, PcModel


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="COM3")
    ap.add_argument("--iters", type=int, default=20, help="so luot do thoi gian moi anh")
    ap.add_argument("--limit", type=int, default=360, help="so anh, giam xuong de thu nhanh")
    a = ap.parse_args()
    here = Path(__file__).resolve().parent

    d = load_digits()                       # chia tap giong het sim/model/train.py
    _, ids = train_test_split(np.arange(len(d.images)), test_size=.2,
                              stratify=d.target, random_state=88)
    ids = ids[:a.limit]

    pc, kit = PcModel(), FpgaClient()
    info = kit.connect(a.port)
    print(f"Kit: LANES={info.lanes}, PL={info.pl_mhz} MHz, {'-O2' if info.optimized else '-O0'}")

    rows, cm = [], np.zeros((10, 10), int)
    feat_arm = feat_pc = same_digit = 0
    start = time.monotonic()
    try:
        for n, i in enumerate(ids):
            img = np.repeat(np.repeat(d.images[i].astype(int) * 4, 2, 0), 2, 1)
            r = kit.infer(img, a.iters)
            f = pc.features(img)
            p, s = pc.classify(f)
            y = int(d.target[i])
            ok_pc = bool(np.array_equal(f, r.features) and np.array_equal(s, r.scores))
            cm[y, r.digit] += 1
            feat_arm += r.matches == 196
            feat_pc += ok_pc
            same_digit += r.digit == p
            rows.append([n, int(i), y, r.digit, p, r.matches, int(ok_pc), r.cycles, r.cpu_us,
                         r.cpu_opt_us, r.fpga_us, r.fpga_reuse_us, r.head_us])
            if (n + 1) % 40 == 0:
                print(f"  {n + 1}/{len(ids)} anh, dung {int(np.trace(cm))}")
    finally:
        kit.disconnect()

    with open(here / "ket_qua_360.csv", "w", newline="") as fh:
        w = csv.writer(fh)
        w.writerow(["stt", "chi_so_goc", "nhan", "kit", "pc", "khop_arm_196", "khop_pc", "chu_ky",
                    "cpu_us", "cpu_toi_uu_us", "fpga_us", "fpga_reuse_us", "lop_tuyen_tinh_us"])
        w.writerows(rows)

    N, good = len(ids), int(np.trace(cm))
    t = np.array([r[8:] for r in rows], float).mean(0)
    fpga = t[3] if info.lanes == 4 else t[2]
    lines = [
        f"Do chinh xac do tren kit      : {good}/{N} = {100 * good / N:.2f}%",
        f"Dac trung FPGA trung C tren ARM: {feat_arm}/{N} anh",
        f"Dac trung va diem trung PC     : {feat_pc}/{N} anh",
        f"Chu so kit trung PC            : {same_digit}/{N} anh",
        f"So chu ky IP                   : {sorted({r[7] for r in rows})}",
        "",
        f"Thoi gian trung binh moi anh (us), {a.iters} luot/anh",
        f"  Conv, C viet thang           : {t[0]:.2f}",
        f"  Conv, C toi uu               : {t[1]:.2f}",
        f"  Conv, FPGA nap ca he so      : {t[2]:.2f}",
        f"  Conv, FPGA he so nap san     : {t[3]:.2f}" if info.lanes == 4 else "",
        f"  Lop tuyen tinh tren ARM      : {t[4]:.2f}",
        f"  Tron ven: C toi uu {t[1] + t[4]:.2f}, FPGA {fpga + t[4]:.2f}, "
        f"nhanh hon {(t[1] + t[4]) / (fpga + t[4]):.2f} lan",
        "",
        "Ma tran nham lan (hang = nhan dung, cot = kit doan)",
        "     " + "".join(f"{c:4d}" for c in range(10)),
        *(f"{r:3d} :" + "".join(f"{v:4d}" for v in cm[r]) for r in range(10)),
        "",
        "PASS" if feat_arm == feat_pc == same_digit == N else "FAIL",
        f"Tong thoi gian chay: {time.monotonic() - start:.1f} s",
    ]
    text = "\n".join(lines)
    (here / "ket_qua_360.txt").write_text(text + "\n", encoding="utf-8")
    print(text)


if __name__ == "__main__":
    main()
