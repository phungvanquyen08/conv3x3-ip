"""Sinh digit_data.h cho firmware va digit_vectors_pkg.sv cho testbench AXI VIP.

Nguon: trained.npz va tap sklearn digits (chia co dinh seed=88,
giong train.py). Chi can chay lai khi huan luyen lai mo hinh.
    python gen_digit_data.py        (ghi sw/fw/digit_data.h va tb/digit_vectors_pkg.sv)
"""
from pathlib import Path

import numpy as np
from sklearn.datasets import load_digits
from sklearn.model_selection import train_test_split

from reference import infer

here = Path(__file__).resolve().parent
root = here.parents[1]
m = np.load(here / "trained.npz")
kernel, bias, shift = m["kernel"], m["bias"], m["shift"]
head, offset = m["head"], m["offset"]


def features(img16):
    f = [infer(img16, kernel[k], int(bias[k]), int(shift[k]))[2] for k in range(4)]
    return np.stack(f, axis=-1).reshape(196)


def upsample(img8):
    return np.repeat(np.repeat(img8.astype(int) * 4, 2, 0), 2, 1)


d = load_digits()
_, test_ids = train_test_split(np.arange(len(d.images)), test_size=.2,
                               stratify=d.target, random_state=88)
img8 = d.images[test_ids].astype(int)
label = d.target[test_ids].astype(int)
feat = np.array([features(upsample(x)) for x in img8])
pred = (feat @ head.astype(int) + offset).argmax(1)
assert np.array_equal(feat[0], m["features"].reshape(196))

# ---------------------------------------------------------------- digit_data.h
out = ["/* Sinh tu dong boi sim/model/gen_digit_data.py, khong sua tay.",
       " * Trong so INT8 tu sim/model/trained.npz; 360 anh kiem thu cua sklearn digits (seed 88). */",
       "#ifndef DIGIT_DATA_H", "#define DIGIT_DATA_H", "#include <stdint.h>",
       f"#define DIGIT_TEST_COUNT {len(label)}"]


def emit(name, ctype, dims, arr, note):
    flat = np.asarray(arr).ravel()
    out.append(f"\n/* {note} */\nstatic const {ctype} {name}{dims} = {{")
    for i in range(0, len(flat), 20):
        out.append("    " + ",".join(map(str, flat[i:i + 20])) + ",")
    out.append("};")


emit("digit_kernel", "int8_t", "[36]", kernel, "4 kernel 3x3")
emit("digit_bias", "int32_t", "[4]", bias, "bias tung kernel")
emit("digit_shift", "uint8_t", "[4]", shift, "so bit dich phai tung kernel")
emit("digit_head", "int8_t", "[1960]", head, "lop tuyen tinh: 196 dac trung x 10 lop, theo hang")
emit("digit_offset", "int32_t", "[10]", offset, "bias lop tuyen tinh")
emit("digit_test_label", "uint8_t", "[DIGIT_TEST_COUNT]", label, "nhan dung")
emit("digit_test_pred", "uint8_t", "[DIGIT_TEST_COUNT]", pred, "du doan cua mo hinh Python, de doi chieu")
emit("digit_test_image", "uint8_t", "[DIGIT_TEST_COUNT * 64]", img8, "anh goc 8x8, gia tri 0..16")
out.append("\n#endif")
(root / "sw/fw/digit_data.h").write_text("\n".join(out) + "\n", encoding="ascii")

# ---------------------------------------------------------------- digit_vectors_pkg.sv
ramp = np.add.outer(4 * np.arange(16), np.arange(16))
ident = np.zeros((3, 3), int)
ident[1, 1] = 1
gold_ramp = infer(ramp, ident, 0, 0)[2].reshape(49)
digit = upsample(img8[0])


def words(arr):
    b = (np.asarray(arr).ravel().astype(int) & 255).tolist()
    b += [0] * (-len(b) % 4)
    return [b[i] | b[i + 1] << 8 | b[i + 2] << 16 | b[i + 3] << 24 for i in range(0, len(b), 4)]


sv = ["// Sinh tu dong boi sim/model/gen_digit_data.py, khong sua tay.",
      "// Vector vang tinh bang mo hinh tham chieu Python (sim/model/reference.py).",
      "package digit_vectors_pkg;"]


def svarr(name, vals, note):
    sv.append(f"  // {note}")
    sv.append(f"  localparam bit [31:0] {name} [0:{len(vals) - 1}] = '{{")
    vals = [f"32'h{int(v) & 0xffffffff:08x}" for v in vals]
    for i in range(0, len(vals), 6):
        sv.append("    " + ", ".join(vals[i:i + 6]) + ("," if i + 6 < len(vals) else ""))
    sv.append("  };")


svarr("RAMP_IMAGE", words(ramp), "anh doc X[r][c] = 4r + c, 64 tu")
svarr("RAMP_GOLD", words(gold_ramp), "ket qua kernel Identity, 13 tu (tu cuoi chi co 1 byte)")
svarr("DIGIT_IMAGE", words(digit), f"anh kiem thu dau tien, nhan {label[0]}, 64 tu")
svarr("DIGIT_GOLD", words(feat[0]), "196 dac trung, thu tu HWC, 49 tu")
svarr("COEF_W", [w for k in range(4) for w in words(kernel[k])], "W0, W1, W2 cua 4 lane")
svarr("COEF_BIAS", bias, "bias 4 lane")
svarr("COEF_SHIFT", shift, "shift 4 lane")
sv.append("endpackage")
(root / "tb/digit_vectors_pkg.sv").write_text("\n".join(sv) + "\n", encoding="ascii")
print("anh:", len(label), "| dung nhan:", int((pred == label).sum()), "| ramp dau/cuoi:", gold_ramp[0], gold_ramp[-1])
