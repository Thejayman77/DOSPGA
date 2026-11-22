"""Diagnostic capture, retention and read-only DOS capability checks."""
from pathlib import Path
import subprocess
import sys
import tempfile
from unicorn.x86_const import UC_X86_REG_AX
repo=Path(__file__).resolve().parents[3]
usb=repo/'gowin/usb'
sys.path.insert(0,str(usb/'dos'))
from usbfiles_model import run
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp)
    for top, sources in (
        ('tb_transaction_trace',['sim/tb_transaction_trace.v','vendor/host/usbh_sie.v','vendor/host/usbh_crc16.v','vendor/host/usbh_crc5.v']),
        ('tb_storage_packet',['sim/tb_storage_packet.v','rtl/usb_storage_packet.v']),
    ):
        subprocess.run(['iverilog','-g2012','-s',top,'-o',str(p/top),*[str(usb/s) for s in sources]],check=True)
        subprocess.run(['vvp',str(p/top)],check=True)
    subprocess.run([str(repo/'tools/asm/bin/jwasm'),'-q','-bin','-DUSB_RESPONSE_TRACE=1','-I'+str(usb/'dos'),'-Fo'+str(p/'UTRACE.COM'),str(usb/'dos/block/UTRACE.asm')],check=True)
    for fault in (None,'transaction_unsupported','response_unsupported'):
        stats={};exits=[];trace=[]
        def intr(cpu,n):
            assert n==0x21
            ax=cpu.reg_read(UC_X86_REG_AX)
            if ax>>8==0x4c:
                exits.append(ax&255);cpu.emu_stop()
            else: assert ax>>8 in (9,2)
        run((p/'UTRACE.COM').read_bytes(),fault=fault,stats=stats,packet_trace=trace,bios_interrupt=intr,
            executor=lambda cpu:cpu.emu_start(0x10100,0,count=100000))
        assert exits==[int(fault is not None)]
        assert {k:v for k,v in stats.items() if k!='instructions'}=={'metadata':1 if fault=='transaction_unsupported' else 7},stats
        assert all(c&3==3 and 66<=((c>>32)&65535)<=72 and before==after for c,before,result,after in trace)
    print('PASS read-only UTRACE supported/unsupported, no USB transactions or mailbox payload writes')
