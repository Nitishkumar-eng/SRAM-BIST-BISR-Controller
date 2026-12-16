"""Render sampled bus cycles from the directed defective-spare trial."""
import csv
from pathlib import Path

with open('build/trace.csv') as f:
    trace = [{k:int(v) for k,v in r.items()} for r in csv.DictReader(f)]
start = next(r['cycle'] for r in trace if r['verify'] and r['logical']==2 and r['en'] and not r['we'])
data = trace[start-5:start+6]
assert data[5]['physical']==17 and data[5]['bad']==1 and data[5]['map']==2
parts = ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 910 385" width="910" height="385">',
         '<title>March verification after skipping defective spare 16</title>',
         '<rect width="910" height="385" rx="12" fill="#102438"/>']
def label(x,y,s,size=15,color='#eef6ff',anchor='start'):
    parts.append(f'<text x="{x}" y="{y}" text-anchor="{anchor}" font-family="monospace" font-size="{size}" fill="{color}">{s}</text>')

mint='#75e0c6'
label(26,38,'SRAM repair   /   Logical row 2 uses spare 17',23)
label(26,67,'Verification pass  ·  16 × 8 array  ·  spare 16 excluded  ·  sampled before rising edges',14,mint)
for j,r in enumerate(data):
    x=174+j*64
    if r['logical']==2:
        parts.append(f'<rect x="{x}" y="86" width="64" height="248" fill="#1c4353"/>')
    parts.append(f'<path d="M{x} 86V334" stroke="#38546b"/>')
    for y,k in [(108,'cycle'),(244,'logical'),(284,'physical')]:
        label(x+32,y,r[k],16,mint if y==284 else '#eef6ff','middle')
    label(x+32,323,('W1' if r['we'] else 'R0') if r['en'] else 'check',14,'#c1d6e8','middle')
for j,k in enumerate(['cycle','en','we','logical','physical','operation']):
    label(26,[108,152,198,244,284,323][j],k,16)
    if k in ('en','we'):
        path=''
        for n,r in enumerate(data):
            y=163+(j-1)*46-25*r[k]
            path+=('M174 '+str(y) if not n else ' V'+str(y))+' h64'
        parts.append(f'<path d="{path}" stroke="{mint}" stroke-width="2.5" fill="none"/>')
label(26,363,'R0 = read zero    W1 = write ones    check = compare the previous synchronous read',14,'#bdcede')
Path('build/repair.svg').write_text('\n'.join(parts+['</svg>'])+'\n')
