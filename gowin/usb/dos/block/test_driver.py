#!/usr/bin/env python3
"""Exercise the assembled SYS through real far strategy/interrupt calls.
Uses the USB packet model, not a replacement for the transport assembly.
"""
import struct
import re
import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from usbfiles_model import run
from test_usbfiles import Disk
from unicorn.x86_const import *
image=Path(sys.argv[1]).read_bytes()
strategy,interrupt=struct.unpack_from('<HH',image,6)
assert image[:4]==b'\xff'*4
n=0
batched="--batch" in sys.argv
mps=next((int(a.split("=")[1]) for a in sys.argv if a.startswith("--mps=")),64)

def scenario(kind):
    stats={}
    disk=Disk(kind)
    media_state={"byte_pio": "--legacy-pio" not in sys.argv, "driver_continuity": "--continuity" in sys.argv}
    def execute(m):
        global n
        m.mem_write(0x10000,image)
        def call(entry):
            # Simulate a DOS far CALL with a sentinel return CS:IP.
            m.mem_write(0x8fff0,struct.pack('<HH',0,0x9000))
            m.mem_write(0x90000,b'\xf4')
            for r,v in ((UC_X86_REG_CS,0x1000),(UC_X86_REG_IP,entry),
                        (UC_X86_REG_SS,0x8000),(UC_X86_REG_SP,0xfff0),
                        (UC_X86_REG_DS,0x3456),(UC_X86_REG_ES,0x2000),
                        (UC_X86_REG_BX,0),(UC_X86_REG_AX,0xabcd),
                        (UC_X86_REG_CX,0x1122),(UC_X86_REG_DX,0x3344),
                        (UC_X86_REG_SI,0x5566),(UC_X86_REG_DI,0x7788),
                        (UC_X86_REG_BP,0x99aa)):
                m.reg_write(r,v)
            m.reg_write(UC_X86_REG_EFLAGS,0x202)
            m.emu_start(0x10000+entry,0x90000,count=20000000)
            assert m.reg_read(UC_X86_REG_CS)==0x9000,'driver did not return'
            assert m.reg_read(UC_X86_REG_SS)==0x8000
            assert m.reg_read(UC_X86_REG_SP)==0xfff4
            assert m.reg_read(UC_X86_REG_DS)==0x3456
            assert m.reg_read(UC_X86_REG_AX)==0xabcd
            for r,v in ((UC_X86_REG_ES,0x2000),(UC_X86_REG_BX,0),
                        (UC_X86_REG_CX,0x1122),(UC_X86_REG_DX,0x3344),
                        (UC_X86_REG_SI,0x5566),(UC_X86_REG_DI,0x7788),
                        (UC_X86_REG_BP,0x99aa)):
                assert m.reg_read(r)==v,(r,v,m.reg_read(r))
        def request(command,start=0,count=1,length=30,buffer=(0x3000,0xfff0)):
            p=bytearray(30);p[0]=length;p[2]=command
            struct.pack_into('<HHHH',p,14,buffer[1],buffer[0],count,0xffff)
            struct.pack_into('<I',p,26,start)
            m.mem_write(0x20000,bytes(p));call(strategy);call(interrupt)
            p=bytes(m.mem_read(0x20000,30))
            return p,struct.unpack_from('<H',p,3)[0]
        p,s=request(0,length=0 if kind=="gpt32" else 30)
        assert s==0x100 and p[13]==1,(kind,s,p.hex())
        end,seg,bpbo,bpbs=struct.unpack_from('<HHHH',p,14)
        assert seg==0x1000 and 0<end<len(image)
        bo,bs=struct.unpack('<HH',m.mem_read(bpbs*16+bpbo,4))
        expected_bpb=bytearray(disk.read(disk.start)[11:64])
        if kind=='gpt32':struct.pack_into('<H',expected_bpb,37,0xffff)
        assert bytes(m.mem_read(bs*16+bo,53))==bytes(expected_bpb)
        n+=1
        # CPU warm reboot reloads software, not the USB device/host. Preserve
        # the model's endpoint toggles and BOT state while loading a fresh SYS.
        # Exercise a read first so this is not just two cold initializations.
        p,s=request(4,0,1)
        assert s==0x100 and bytes(m.mem_read(0x3fff0,512))==disk.read(disk.start)
        m.mem_write(0x10000,image)
        p,s=request(0,length=0)
        assert s==0x100 and p[13]==1,('warm mount',kind,s,p.hex())
        p,s=request(4,1,1)
        assert s==0x100 and bytes(m.mem_read(0x3fff0,512))==disk.read(disk.start+1)
        n+=3
        # Recovery code/workspace must remain inside the returned resident extent.
        m.mem_write(0x10000+end,b'\xcc'*(len(image)-end))
        for command,length,status in ((0,0,0x8103),(0,30,0x8103),(4,12,0x8105),(2,13,0x8105),(4,21,0x8105),(8,21,0x8105),(99,30,0x8103)):
            p,s=request(command,length=length)
            assert s==status,(kind,command,length,s)
            n+=1
        for command in (1,2,13,14,15):
            p,s=request(command)
            assert s==0x100,(kind,command,s)
            if command==1:assert p[14]==1
            if command==2:assert struct.unpack_from('<HH',p,18)==(bo,bs)
            n+=1
        for start,count in ((0,1),(1,3),(32,2),(4,7),(4,8),(4,9),(4,16),(4,32),(4,127)):
            stats.clear()
            p,s=request(4,start,count)
            assert stats.get("scsi_28")==((count+7)//8 if batched else count),stats
            assert (s,struct.unpack_from('<H',p,18)[0])==(0x100,count),(kind,start,s,p.hex())
            assert bytes(m.mem_read(0x3fff0,count*512))==b''.join(disk.read(disk.start+start+i) for i in range(count))
            n+=1
        if '--continuity' in sys.argv:
            # DOS media/BPB queries must preserve our own verified state,
            # while intervening raw clients refresh metadata without BOT reset.
            for command in (1,2,13,14,15):
                p,s=request(command);assert s==0x100
                stats.clear();p,s=request(4,0,8)
                assert s==0x100 and stats.get('control',0)==0,stats
                n+=1
            media_state['external_use']=True
            stats.clear();p,s=request(4,0,8)
            assert s==0x100 and stats.get('control')==1,stats
            stats.clear();p,s=request(4,0,8)
            assert s==0x100 and stats.get('control',0)==0,stats
            n+=2
            bios_arg=next((a.split('=',1)[1] for a in sys.argv if a.startswith('--bios=')),None)
            listing_arg=next((a.split('=',1)[1] for a in sys.argv if a.startswith('--listing=')),None)
            # BIOS intentionally declines protective GPT boot. Exercise actual
            # INT13 handoffs on the legacy bootable fixture instead.
            if bios_arg and kind != 'gpt32':
                bios=Path(bios_arg).read_bytes();listing=Path(listing_arg).read_text(errors='replace')
                def sym(name):
                    line=next(l for l in listing.splitlines() if l.startswith(name+' '))
                    return int(re.search(r'\b([0-9A-F]+)h?\s+(?:_TEXT|USB_RAM)\b',line)[1],16)
                m.mem_write(0xfc000,bios);m.mem_write(0x494,struct.pack('<H',512))
                def bios_call(name,irq=False):
                    for reg,val in ((UC_X86_REG_CS,0xf000),(UC_X86_REG_SS,0),(UC_X86_REG_SP,0x7000),(UC_X86_REG_DS,0x6000),(UC_X86_REG_ES,0x7000),(UC_X86_REG_SI,0x100),(UC_X86_REG_AX,0x4200),(UC_X86_REG_DX,0x81),(UC_X86_REG_EFLAGS,0x202)):
                        m.reg_write(reg,val)
                    m.mem_write(0x7000,struct.pack('<HHH',0x6000,0,0x202))
                    m.mem_write(0x60100,struct.pack('<BBHHHQ',16,0,8,0,0x7000,1))
                    m.emu_start(0xf0000+sym(name),0x6000 if irq else 0xf6000,count=5000000)
                    assert m.reg_read(UC_X86_REG_IP)==0x6000
                    assert not m.reg_read(UC_X86_REG_EFLAGS)&1
                # Synthetic partition fixtures have no boot code; supply a tiny
                # valid MBR prefix so BIOS disk discovery accepts this test disk.
                disk.sectors[0][:2]=b'\xeb\xfe'
                bios_call('usb_boot_init');bios_call('usb_boot')
                for _ in range(2):
                    stats.clear();p,s=request(4,0,8)
                    assert s==0x100 and stats.get('control')==1,stats
                    stats.clear();p,s=request(4,0,8)
                    assert s==0x100 and stats.get('control',0)==0,stats
                    stats.clear();bios_call('int13',True)
                    assert stats.get('control')==1,stats
                    assert bytes(m.mem_read(0x70000,4096))==b''.join(disk.read(i) for i in range(1,9))
                    stats.clear();bios_call('int13',True)
                    assert stats.get('control',0)==0,stats
                    n+=4
                print('PASS actual BIOS/driver ownership handoffs:',kind)
        # Failed request-boundary control transfer: one retry, then return
        # to DOS on persistent failure; never retry against changed media.
        for failures, replacement, expected, attempts in (
                (1, False, 0x100, 1), (5, False, 0x8102, 2),
                (1, True, 0x8102, 1)):
            media_state.clear()
            media_state.update(control_failures=failures, replace_on_failure=replacement, external_use=True)
            p,s=request(4,0,1)
            assert s==expected, ('control recovery', kind, s, expected)
            assert media_state['failed_controls']==attempts
            assert struct.unpack_from('<H',p,18)[0]==(1 if s==0x100 else 0)
            if s==0x100:
                assert bytes(m.mem_read(0x3fff0,512))==disk.read(disk.start)
            n+=1
        media_state.clear()
        for command in (8,9):
            p,s=request(command)
            assert s==0x8100 and struct.unpack_from('<H',p,18)[0]==0
            n+=1
        # Removal latches invalidity, even if the same generation reappears.
        media_state.clear();media_state['ready']=False
        for command in (1,4,2):
            p,s=request(command)
            assert s==(0x100 if command==1 else 0x8102)
            if command==1:assert p[14]==0xff
            n+=1
        media_state.clear()
        p,s=request(4);assert s==0x8102;n+=1
        p,s=request(1);assert s==0x100 and p[14]==0xff;n+=1
        p,s=request(2);assert s==0x100;n+=1
        p,s=request(1);assert s==0x100 and p[14]==1;n+=1
        p,s=request(4);assert s==0x100;n+=1
        # Reinsert repeatedly: reads cannot adopt a generation before DOS
        # has had a chance to flush its caches and issue Build BPB.
        for generation in (2,3,4):
            media_state['generation']=generation
            for _ in range(2):
                p,s=request(1);assert s==0x100 and p[14]==0xff;n+=1
            p,s=request(4);assert s==0x8102;n+=1
            p,s=request(2);assert s==0x100;n+=1
            p,s=request(4);assert s==0x100;n+=1
        # Replace with another FAT family/geometry and verify new BPB/data.
        replacement=Disk('fat16' if kind=='gpt32' else 'gpt32')
        disk.__dict__.update(replacement.__dict__)
        media_state['generation']=5
        p,s=request(1);assert s==0x100 and p[14]==0xff
        p,s=request(2);assert s==0x100
        wanted=bytearray(disk.read(disk.start)[11:64])
        if disk.kind=='gpt32':struct.pack_into('<H',wanted,37,0xffff)
        assert bytes(m.mem_read(bs*16+bo,53))==wanted
        p,s=request(4);assert s==0x100
        assert bytes(m.mem_read(0x3fff0,512))==disk.read(disk.start)
        n+=3
        # Invalid replacement cannot publish half-built geometry. A later
        # supported medium can still recover without reloading the SYS.
        old_bpb=bytes(m.mem_read(bs*16+bo,53))
        boot=disk.sectors[disk.start];boot[510:]=b'\x00\x00'
        media_state['generation']=6
        p,s=request(2);assert s==0x8102
        assert bytes(m.mem_read(bs*16+bo,53))==old_bpb
        p,s=request(4);assert s==0x8102
        boot[510:]=b'\x55\xaa';media_state['generation']=7
        p,s=request(2);assert s==0x100
        n+=3
        # Replacement while mount parsing is in progress must never commit.
        media_state['generation']=8
        def replace_during_parse(lba, count):
            media_state['generation']=9
            media_state.pop('on_read',None)
        media_state['on_read']=replace_during_parse
        p,s=request(2);assert s==0x8102
        p,s=request(1);assert s==0x100 and p[14]==0xff
        p,s=request(2);assert s==0x100
        n+=3
        # A failed batch must not publish any of its bytes. Earlier complete
        # batches remain counted; single-sector fallback retains old behavior.
        for removal in (2,9):
            read_count=0
            def remove_during_read(lba,count):
                nonlocal read_count
                read_count+=1
                if read_count==removal:media_state['ready']=False
            media_state['on_read']=remove_during_read
            m.mem_write(0x3fff0,b'\xa5'*(10*512))
            p,s=request(4,0,10)
            done=((removal-1)//8)*8 if batched else removal-1
            assert s==0x8102 and struct.unpack_from('<H',p,18)[0]==done,(s,p.hex())
            assert bytes(m.mem_read(0x3fff0,done*512))==b''.join(disk.read(disk.start+i) for i in range(done))
            assert bytes(m.mem_read(0x3fff0+done*512,(10-done)*512))==b'\xa5'*((10-done)*512)
            media_state.clear();media_state['generation']=10+removal
            p,s=request(2);assert s==0x100
            p,s=request(4);assert s==0x100
            n+=3
        # Failed transport batches cannot publish incomplete data.
        for fail_at in (1,9):
            for fault in ('bad_tag','data_timeout_persistent'):
                read_count=0
                def fault_during_read(lba,count):
                    nonlocal read_count
                    read_count+=1
                    if read_count==fail_at:media_state['fault']=fault
                media_state['on_read']=fault_during_read
                m.mem_write(0x3fff0,b'\xa5'*(10*512))
                p,s=request(4,0,10)
                done=((fail_at-1)//8)*8 if batched else fail_at-1
                assert s==0x8102 and struct.unpack_from('<H',p,18)[0]==done,(fault,s,p.hex())
                assert bytes(m.mem_read(0x3fff0,done*512))==b''.join(disk.read(disk.start+i) for i in range(done))
                assert bytes(m.mem_read(0x3fff0+done*512,(10-done)*512))==b'\xa5'*((10-done)*512)
                media_state['fault']=None;media_state.pop('on_read',None)
                # Port recovery is a new generation: DOS must rebuild BPB.
                p,s=request(4,0,10);assert s==0x8102
                p,s=request(2);assert s==0x100
                p,s=request(4,0,10)
                assert s==0x100 and struct.unpack_from('<H',p,18)[0]==10
                n+=2
        # Validated batches still obey the caller's 1MiB physical boundary,
        # returning only sectors actually copied, without wrapping to low RAM.
        m.mem_write(0xffe00,b'\xa5'*1024)
        p,s=request(4,0,9,buffer=(0xffe0,0))
        assert s==0x810b and struct.unpack_from('<H',p,18)[0]==1
        assert bytes(m.mem_read(0xffe00,512))==disk.read(disk.start)
        assert bytes(m.mem_read(0x100000,512))==b'\xa5'*512
        n+=1
        print('PASS SYS mount/recovery, retained parser, generation races, BPB, reads and write protection:',kind)
    run(b'',disk=disk,executor=execute,media_state=media_state,stats=stats,mps=mps)
for kind in ('gpt32','fat16'):
    scenario(kind)
print(f'PASS: {n} assembled SYS integration checks')
