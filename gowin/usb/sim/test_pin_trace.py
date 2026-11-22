"""Frozen physical-pin recorder through real mailbox, PHY and independent decode."""
from pathlib import Path
import subprocess,tempfile
from decode_pin_capture import decode_words
repo=Path(__file__).resolve().parents[3];usb=repo/'gowin/usb'
with tempfile.TemporaryDirectory() as td:
    p=Path(td)
    for top,sources in [('tb_pin_trace',['sim/tb_pin_trace.v','rtl/usb_pin_trace.v']),('tb_pin_segments',['sim/tb_pin_segments.v','rtl/usb_pin_trace.v']),('tb_storage_packet',['sim/tb_storage_packet.v','rtl/usb_storage_packet.v'])]:
        subprocess.run(['iverilog','-g2012','-s',top,'-o',str(p/top),*[str(usb/s) for s in sources]],check=True)
        subprocess.run(['vvp',str(p/top)],check=True)
    sources=[usb/'sim/tb_hub.v']
    for directory in ('rtl','vendor/host','vendor/phy'):sources.extend(sorted((usb/directory).glob('*.v')))
    subprocess.run(['iverilog','-g2012','-DGW_USB_STORAGE','-I',str(usb/'vendor/host'),'-s','tb_hub','-Ptb_hub.STORAGE=1','-Ptb_hub.MOUSE_ENABLE=1','-o',str(p/'sim'),*map(str,sources)],check=True)
    run=subprocess.run(['vvp',str(p/'sim'),'+MODE=17','+OUT_FIXTURE='+str(usb/'sim/fixtures/uout5-write.hex'),'+PIN_DUMP='+str(p/'pins.hex')],capture_output=True,text=True,timeout=60)
    assert run.returncode==0,run.stdout+run.stderr
    words=[int(w,16) for w in (p/'pins.hex').read_text().split()]
    fixture=bytes(int(w,16) for w in (usb/'sim/fixtures/uout5-write.hex').read_text().split())
    for index,(lo,hi) in enumerate(((0,256),(256,640),(640,1024))):
        # Decode each independent time window, padded only AFTER real samples.
        window=words[lo:hi]+[0xaaaa]*(1024-(hi-lo))
        packets=decode_words(window)
        assert len(packets)>=3 and not any('decode_error' in q for q in packets),packets
        raw=[bytes.fromhex(q['bytes']) for q in packets[:3]]
        expected=fixture[:31] if index==0 else fixture[31+(index-1)*64:31+index*64]
        assert raw[0]==bytes.fromhex('e1047a') and raw[1][0]==(0x4b if index==1 else 0xc3) and raw[1][1:-2]==expected and raw[2]==b'\xd2'
        bad=list(window);sample=packets[1]['start_sample']+2;bad[sample//8]^=3<<(2*(sample%8))
        assert 'decode_error' in decode_words(bad)[1]
    print('PASS three independent pin windows: CBW and first two DATA packets, tokens, CRC, ACK; disturbed sample negative controls')
