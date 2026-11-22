"""Check output enable and EOP with a delayed passive pullup, no RX PHY oracle."""
from pathlib import Path
import argparse, subprocess, tempfile

def check(path):
    rows=[tuple(int(x, 2 if i in (1,3) else 10) for i,x in enumerate(l.split())) for l in path.read_text().splitlines()]
    groups=[]; group=[]
    for row in rows:
        if not row[2]: group.append(row)
        elif group:
            groups.append((group,row));group=[]
    assert len(groups)==3, len(groups)
    failures=[]
    for n,(g,released) in enumerate(groups):
        eop=next(i for i,r in enumerate(g) if r[3]==0)
        se0=0
        while eop+se0<len(g) and g[eop+se0][3]==0: se0+=1
        active_j=len(g)-eop-se0
        print(f'packet {n}: driven SE0={se0} clocks, driven final J={active_j} clocks')
        if se0!=8 or active_j!=4: failures.append(f'packet {n}: EOP must drive SE0 8 clocks then J 4 clocks')
        assert all(r[3]==2 for r in g[eop+se0:])
        # Independently recover every byte including terminal stuffing from pins.
        start=next(i for i,r in enumerate(g) if r[1]==1)
        bits=[];prior=2;ones=0
        assert (eop-start)%4==0
        for i in range(start,eop,4):
            line=g[i][1]; assert all(r[1]==line for r in g[i:i+4])
            bit=int(line==prior);prior=line
            if ones==6: assert bit==0;ones=0
            else: bits.append(bit);ones=ones+1 if bit else 0
        assert ones!=6 and len(bits)%8==0
        data=bytes(sum(bits[i+j]<<j for j in range(8)) for i in range(0,len(bits),8))
        assert data==(b'\x80\xd2',b'\x80\xe1\x02\x81',b'\x80\xc3\xff\xff\xfc')[n],data.hex()
        after=[r for r in rows if released[0]<=r[0]<released[0]+8]
        if not all(r[1]==2 for r in after): failures.append(f'packet {n}: passive rise extends SE0 after release')
    assert not failures,'; '.join(failures)
    print('PASS EOP actively driven J; delayed pullup; exact bytes and terminal stuffing')

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--output',type=Path);a=p.parse_args()
    usb=Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory() as temp:
        out=a.output or Path(temp);out.mkdir(parents=True,exist_ok=True)
        subprocess.run(['iverilog','-g2012','-s','tb_phy_eop','-o',str(out/'sim'),str(usb/'sim/tb_phy_eop.v'),str(usb/'vendor/phy/usb_fs_phy.v')],check=True)
        subprocess.run(['vvp',str(out/'sim')],cwd=out,check=True,timeout=10)
        check(out/'eop-pins.txt')
