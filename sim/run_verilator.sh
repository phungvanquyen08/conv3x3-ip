#!/usr/bin/env bash
# Mo phong khoi luong lon bang Verilator va chung minh SAT bang Yosys (Linux, WSL).
# Can: verilator 5, yosys (hoac yowasp-yosys), python3 voi numpy va scikit-learn.
set -euo pipefail
cd "$(dirname "$0")/.."
out=sim/build
mkdir -p "$out"
core=(rtl/{window3x3,conv_mac9,relu_requant,maxpool2x2,filter_lane,conv3x3_core}.sv)
ip=("${core[@]}" rtl/{axi_lite_slave,conv3x3_ip}.sv)

sim() {     # sim <ten> <top> <tham so verilator va file nguon...>
    local dir=$out/$1 top=$2
    shift 2
    verilator --binary --timing --top-module "$top" -CFLAGS '-std=c++20' -j 2 --Mdir "$dir" "$@"
}

# 1. Khoi luong tu hoa lai
sim quant tb_quant rtl/relu_requant.sv tb/tb_quant.sv
"$out/quant/Vtb_quant"

yosys=yosys
command -v yosys >/dev/null || yosys=yowasp-yosys
"$yosys" -s sim/prove_quant.ys >"$out/sat.log" 2>&1
grep -q 'no model found: SUCCESS' "$out/sat.log"
echo 'PASS SAT relu_requant'

# 2. Khoi giao tiep AXI4-Lite
sim axi tb_axi_stress --assert rtl/axi_lite_slave.sv tb/tb_axi_stress.sv
"$out/axi/Vtb_axi_stress"

# 3. Loi tinh toan va 4. khoi IP
python3 sim/model/gen_vectors.py "$out/vectors_full.txt" --all-digits
for n in 1 4; do
    sim "core$n" tb_core -GLANES="$n" "${core[@]}" tb/tb_core.sv
    "$out/core$n/Vtb_core"
    sim "ip$n" tb_ip -GLANES="$n" -MAKEFLAGS OPT_FAST=-O0 --output-split 0 "${ip[@]}" tb/tb_ip.sv
    "$out/ip$n/Vtb_ip" +VECTORS="$out/vectors_full.txt"
done

# 5. Cai bon loi vao RTL, bo kiem tra phai phat hien ca bon
python3 sim/check_mutations.py
