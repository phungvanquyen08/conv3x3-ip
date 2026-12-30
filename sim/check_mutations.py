"""Confirm four known RTL defects are detected. Changes are isolated in a temporary copy."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
faults = [
    ('window3x3.sv', 'col >= 2', 'col >= 1', 'window pos'),
    ('relu_requant.sv', "{7'd0,aligned[0]}", "8'd0", 'quant'),
    ('maxpool2x2.sv', 'row == 13 && col == 13', 'row == 13 && col == 11', 'bad measured latency'),
    ('conv3x3_ip.sv', 'bank[out_addr] <= out_data[31:8];', 'bank[out_addr] <= out_data[23:0];', 'retry output'),
]
with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    vectors = work/'vectors.txt'
    subprocess.run([sys.executable,str(root/'sim/model/gen_vectors.py'),str(vectors)],check=True)
    for i, (name, good, bad, marker) in enumerate(faults):
        rtl = work/str(i)/'rtl'
        shutil.copytree(root/'rtl',rtl)
        file = rtl/name
        source = file.read_text()
        assert source.count(good)==1
        file.write_text(source.replace(good,bad))
        build = rtl.parent/'obj'
        subprocess.run(['verilator','--binary','-MAKEFLAGS','OPT_FAST=-O0','--output-split','0','--timing','--top-module','tb_ip','-GLANES=4',
                        '-CFLAGS','-std=c++20','-j','2','--Mdir',str(build),
                        *map(str,sorted(rtl.glob('*.sv'))),str(root/'tb/tb_ip.sv')],
                       check=True,stdout=subprocess.DEVNULL)
        run = subprocess.run([str(build/'Vtb_ip'),f'+VECTORS={vectors}'],cwd=work,
                             stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        if run.returncode==0 or marker not in run.stdout:
            raise RuntimeError(f'{name}: expected detection {marker!r}, got {run.stdout}')
        print(f'DETECTED {name} | {run.stdout.splitlines()[0]}')
