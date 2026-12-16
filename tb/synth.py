"""Compare only the controller with a fixed 256 x 32 logical memory."""
import csv
import re
import subprocess
from pathlib import Path

out = Path('build')
out.mkdir(exist_ok=True)
version = subprocess.check_output(['yosys', '-V'], text=True).strip()
print(version)
with (out/'synthesis.csv').open('w') as f:
    rows = csv.writer(f, lineterminator='\n')
    rows.writerow(['spares','logical_words','bits','generic_cells','flip_flops','muxes'])
    for slots in [1,2,4]:
        cmd = ('read_verilog -sv rtl/sram_bisr.sv; '
               f'chparam -set SPARES {slots} sram_bisr; '
               'synth -top sram_bisr -noabc; check -assert; stat')
        log = subprocess.check_output(['yosys','-p',cmd], text=True)
        (out/f'synth-{slots}.log').write_text(log)
        last = log.rsplit('=== sram_bisr ===',1)[1]
        cells = dict((cell,int(count)) for cell,count in
                     re.findall(r'^\s+(\$_\w+)\s+(\d+)\s*$',last,re.M))
        total = int(re.search(r'Number of cells:\s+(\d+)',last)[1])
        assert sum(cells.values())==total
        rows.writerow([slots,256,32,total,sum(v for k,v in cells.items() if 'DFF' in k),cells['$_MUX_']])
print((out/'synthesis.csv').read_text())
