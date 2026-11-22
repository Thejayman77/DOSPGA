"""Decode actual simulated pins without using the RTL receive PHY.

Fixed 48MHz/12Mbps simulation sampling; not a physical bus analyzer.
Checks SYNC, NRZI, stuffing, PID complement, token CRC5, DATA CRC16,
EOP duration and exact guarded-WRITE bytes. No DUT internals in decoder.
"""
from pathlib import Path
import subprocess,tempfile

def decode_packet(rows):
    assert all(dev==1 for _,_,_,dev in rows), 'bus contention'
    levels=[line for _,line,_,_ in rows]
    start=levels.index(1)  # first K after idle J
    end=levels.index(0,start)
    assert (end-start)%4==0,'partial bit before EOP'
    assert levels[end:end+8]==[0]*8 and levels[end+8]==2,'bad EOP width/termination'
    bits=[];prior=2;ones=0
    for pos in range(start,end,4):
        line=levels[pos]
        assert line in (1,2) and levels[pos:pos+4]==[line]*4,'invalid bit width or SE1'
        bit=int(line==prior);prior=line
        if ones==6:
            assert bit==0,'missing stuffed zero'
            ones=0
        else:
            bits.append(bit);ones=ones+1 if bit else 0
    assert ones!=6,'missing terminal stuffed zero'
    assert len(bits)%8==0,'partial decoded byte'
    data=bytes(sum(bits[i+j]<<j for j in range(8)) for i in range(0,len(bits),8))
    assert data[0]==0x80,'bad SYNC'
    data=data[1:];pid=data[0]
    assert (pid&15)^(pid>>4)==15,'bad PID complement'
    if pid in (0xe1,0x69,0xa5,0x2d):
        assert len(data)==3,'token length'
        token=int.from_bytes(data[1:],'little');crc=31
        for bit in range(11):crc=(crc>>1)^(0x14 if (crc^(token>>bit))&1 else 0)
        assert crc^31==token>>11,'bad token CRC5'
    elif pid in (0xc3,0x4b):
        crc=65535
        for byte in data[1:]:
            crc^=byte
            for bit in range(8):crc=(crc>>1)^(0xa001 if crc&1 else 0)
        assert crc==0xb001,'bad DATA CRC16'
    else:assert len(data)==1,'handshake length'
    return data

def packets(path):
    group=[]
    for line in path.read_text().splitlines():
        cycle,pins,host,dev=line.split();row=(int(cycle),int(pins,2),int(host),int(dev))
        group.append(row)
        if row[2]:
            yield group,decode_packet(group)
            group=[]
    assert not group,'unterminated host drive'

if __name__=='__main__':
    repo=Path(__file__).resolve().parents[3];usb=repo/'gowin/usb'
    fixture=bytes(int(x,16) for x in (usb/'sim/fixtures/uout5-write.hex').read_text().split())
    with tempfile.TemporaryDirectory() as tmp:
        p=Path(tmp);sources=[usb/'sim/tb_hub.v']
        for directory in ('rtl','vendor/host','vendor/phy'):sources.extend(sorted((usb/directory).glob('*.v')))
        subprocess.run(['iverilog','-g2012','-DGW_USB_STORAGE','-I',str(usb/'vendor/host'),'-s','tb_hub','-Ptb_hub.STORAGE=1','-Ptb_hub.MOUSE_ENABLE=1','-o',str(p/'sim'),*map(str,sources)],check=True)
        result=subprocess.run(['vvp',str(p/'sim'),'+MODE=17','+OUT_FIXTURE='+str(usb/'sim/fixtures/uout5-write.hex'),'+WIRE_LOG='+str(p/'pins.txt')],capture_output=True,text=True,timeout=60)
        assert result.returncode==0,result.stdout+result.stderr
        decoded=list(packets(p/'pins.txt'));out=[];token=None
        for rows,data in decoded:
            if data[0] in (0xe1,0x69,0x2d):token=data
            elif data[0] in (0xc3,0x4b) and token and token[0]==0xe1:
                raw=int.from_bytes(token[1:],'little')
                assert raw&127==4 and (raw>>7)&15==4
                out.append(data)
        assert len(out)==9
        for i,data in enumerate(out):
            assert data[0]==(0x4b if i%2 else 0xc3)
            assert data[1:-2]==(fixture[:31] if i==0 else fixture[31+(i-1)*64:31+i*64])
        # Negative controls on raw samples, not on the RTL receiver.
        rows=next(rows for rows,data in decoded if data[0] in (0xc3,0x4b))
        bad=list(rows);start=next(i for i,r in enumerate(bad) if r[1]==1)
        c,line,h,d=bad[start+2];bad[start+2]=(c,2,h,d)
        try:decode_packet(bad)
        except AssertionError:pass
        else:raise AssertionError('malformed bit width accepted')
        bad=list(rows);end=next(i for i,r in enumerate(bad[start:],start) if r[1]==0)
        c,line,h,d=bad[end+6];bad[end+6]=(c,2,h,d)
        try:decode_packet(bad)
        except AssertionError:pass
        else:raise AssertionError('short EOP accepted')
        print(f'PASS independent raw-pin decoder: {len(decoded)} packets; exact9 OUT token/PID/payload/CRC, bit widths/stuffing/EOP; malformed-bit and EOP controls')
