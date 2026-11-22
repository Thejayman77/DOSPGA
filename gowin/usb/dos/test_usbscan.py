#!/usr/bin/env python3
"""Execute the actual 80186 COM against an independent packet/mailbox model.
Requires unicorn. This validates software, not the FPGA or a real USB drive.
Usage: python test_usbscan.py /path/to/USBSCAN.COM
"""
import struct
import sys
from unicorn import Uc, UC_ARCH_X86, UC_MODE_16, UC_HOOK_INSN, UC_HOOK_INTR, UC_HOOK_CODE
from unicorn.x86_const import *


def run(binary, mps=64, fault=None):
    u = Uc(UC_ARCH_X86, UC_MODE_16)
    u.mem_map(0, 0x200000)
    u.mem_write(0x10100, binary)
    for r in (UC_X86_REG_CS, UC_X86_REG_DS, UC_X86_REG_ES, UC_X86_REG_SS):
        u.reg_write(r, 0x1000)
    u.reg_write(UC_X86_REG_SP, 0xfffe)
    regs = [0]*8
    buf = bytearray(512)
    pointer = 0
    result = 0
    status = 0
    text = []
    exitcode = None
    ticks = 0
    accepted = [0, 0]
    controls = []
    cbw = bytearray()
    stream = bytearray()
    phase = 'cbw'
    tag = 0
    opcode = 0
    reads = []
    csw_status = 0
    injected = False
    sector = bytearray(512)
    sector[510:] = b'\x55\xaa'
    sector[450] = 0x0b
    struct.pack_into('<II',sector,454,2048,4096)
    boot = bytearray(512)
    boot[:3] = b'\xeb\x3c\x90'
    struct.pack_into('<HBHB',boot,11,512,8,32,2)
    boot[510:] = b'\x55\xaa'
    if fault == 'superfloppy': sector[:] = boot
    if fault == 'extended': sector[450] = 0x0f
    if fault == 'gpt': sector[450] = 0xee
    if fault == 'no_signature': sector[510:] = bytes(2)
    if fault == 'out_of_bounds': struct.pack_into('<II',sector,454,65530,100)
    naks = duplicates = 0
    ident = bytes([0,0x80,0,1,31,0,0,0]) + b'TESTVEND' + b'USB TEST DEVICE ' + b'1.00'
    assert len(ident) == 36
    info = 1 | 5<<1 | 1<<16 | 2<<20 | mps<<24 | mps<<31 | mps<<38 | 1<<45 | 3<<53 | 1<<64

    def command():
        nonlocal result, status, phase, stream, naks, duplicates, tag, opcode, csw_status, injected
        c = sum(w << (16*i) for i,w in enumerate(regs))
        op = c & 3
        count = (c >> 32) & 65535
        offset = (c >> 22) & 1023
        result = 0
        status = 2
        if op == 3:
            assert count == 10 and offset == 0
            buf[:10] = info.to_bytes(10, 'little')
            result = 10
            return
        assert (c >> 2) & 127 == 5
        assert c >> 112 == 1
        assert (c >> 14) & 255 == mps
        assert offset == 0
        if fault == 'disconnect':
            result = 0x180000
            return
        if fault == 'timeout':
            status = 1
            return
        if op == 0:
            setup = (c >> 48).to_bytes(10, 'little')[:8]
            req, val, index = struct.unpack('<HHH', setup[:6])
            controls.append((req,val,index,count))
            if req == 0xff21:
                assert val == index == count == 0
            elif req == 0x0102:
                assert val == count == 0 and index in (0x81,2)
                accepted[0 if index == 0x81 else 1] = 0
            else:
                assert req == 0xfea1 and val == index == 0 and count == 1
                if fault == 'maxlun_stall':
                    result = 0x1e0000
                else:
                    buf[0] = 0
                    result = 1
            return
        direction = 0 if op == 1 else 1
        assert (c >> 9) & 15 == (1 if direction == 0 else 2)
        assert (c >> 13) & 1 == accepted[direction]
        assert 0 < count <= mps
        if fault == 'nak_forever' or (fault == 'nak' and naks < 3):
            naks += 1
            result = 1 << 24
            return
        if fault == 'duplicate' and direction == 0 and duplicates == 0:
            duplicates += 1
            result = 1 << 25
            return
        if fault == 'bulk_stall':
            result = 0x1e0000
            return
        if fault == 'data_stall' and direction == 0 and phase == 'data' and opcode == 0x28 and not injected:
            injected = True
            phase = 'status'
            stream = bytearray(b'USBS'+struct.pack('<II',tag,512)+b'\x01')
            result = 0x1e0000
            return
        if fault == 'csw_stall' and direction == 0 and phase == 'status' and not injected:
            injected = True
            result = 0x1e0000
            return
        accepted[direction] ^= 1
        if direction == 1:
            assert phase == 'cbw'
            cbw.extend(buf[:count])
            assert len(cbw) <= 31
            if len(cbw) == 31:
                assert cbw[:4] == b'USBC' and cbw[12:14] == b'\x80\x00'
                tag_new, length = struct.unpack_from('<II',cbw,4)
                assert tag_new == tag+1
                tag = tag_new
                opcode = cbw[15]
                assert opcode in (0x12,0x25,0x28,3), ('unexpected/write opcode',opcode)
                csw_status = 1 if fault == 'csw_fail' and opcode != 3 else 0
                if opcode == 0x12:
                    assert length == 36 and cbw[14] == 6
                    payload = ident
                elif opcode == 0x25:
                    assert length == 8 and cbw[14] == 10
                    payload = struct.pack('>II',0xffffffff if fault == 'cap16' else 65535,4096 if fault == 'non512' else 512)
                elif opcode == 3:
                    assert length == 18
                    payload = bytes([0x70,0,6,0,0,0,0,10,0,0,0,0,0x29,0,0,0,0,0])
                else:
                    lba = struct.unpack_from('>I',cbw,17)[0]
                    assert length == 512 and cbw[22:24] == b'\x00\x01'
                    assert lba in (0,2048), ('out of bounds/unexpected read',lba)
                    reads.append(lba)
                    payload = bytes(sector if lba == 0 else boot)
                    if fault == 'changed_read' and len(reads) == 2:
                        payload = bytes([payload[0]^1])+payload[1:]
                phase = 'data'
                stream = bytearray(payload if fault != 'short_data' else payload[:4])
                cbw.clear()
            result = count
        else:
            assert phase in ('data','status')
            n = min(count,len(stream))
            buf[:n] = stream[:n]
            del stream[:n]
            result = n
            if not stream:
                if phase == 'data':
                    phase = 'status'
                    stream = bytearray(b'USBS'+struct.pack('<II',tag+1 if fault == 'bad_tag' else tag,1 if fault == 'residue' else 0)+bytes([csw_status]))
                else:
                    phase = 'cbw'

    def out(uc, port, size, value, data):
        nonlocal pointer,status
        assert size == 2 and 0x260 <= port <= 0x27c and port % 2 == 0
        if port < 0x270:
            regs[(port-0x260)//2] = value
        elif port == 0x270:
            if value & 1:
                command()
            elif value & 2:
                status = 0
        elif port == 0x276:
            pointer = value & 511
        elif port == 0x278:
            buf[pointer] = value & 255
            pointer = (pointer+1) & 511
        else:
            raise AssertionError(('unexpected OUT',hex(port)))

    def inp(uc, port, size, data):
        nonlocal pointer
        assert size == 2
        if port == 0x27a: return 1
        if port == 0x270: return status
        if port == 0x272: return result & 65535
        if port == 0x274: return result >> 16
        if port == 0x278:
            v = buf[pointer]
            pointer = (pointer+1)&511
            return v
        raise AssertionError(('unexpected IN',hex(port)))

    def intr(uc, number, data):
        nonlocal exitcode
        assert number == 0x21
        ax = uc.reg_read(UC_X86_REG_AX)
        if ax >> 8 == 9:
            a = uc.reg_read(UC_X86_REG_DS)*16+uc.reg_read(UC_X86_REG_DX)
            text.append(bytes(uc.mem_read(a,1024)).split(b'$',1)[0].decode('ascii'))
        elif ax >> 8 == 2:
            text.append(chr(uc.reg_read(UC_X86_REG_DX)&255))
        elif ax >> 8 == 0x4c:
            exitcode = ax & 255
            uc.emu_stop()
        else:
            raise AssertionError(hex(ax))

    def clock(uc, address, size, data):
        nonlocal ticks
        ticks += 1
        uc.mem_write(0x46c,struct.pack('<I', ticks//1000))

    u.hook_add(UC_HOOK_INSN, inp, None, 1, 0, UC_X86_INS_IN)
    u.hook_add(UC_HOOK_INSN, out, None, 1, 0, UC_X86_INS_OUT)
    u.hook_add(UC_HOOK_INTR, intr)
    u.hook_add(UC_HOOK_CODE, clock)
    u.emu_start(0x10100, 0x20000, count=1000000)
    assert exitcode is not None, 'program failed to terminate'
    good = fault in (None,'nak','duplicate','maxlun_stall','superfloppy','gpt','extended','no_signature','out_of_bounds','data_stall','csw_stall')
    limited = fault in ('non512','cap16')
    output = ''.join(text)
    assert exitcode == (0 if good else 2 if limited else 1), (mps,fault,exitcode,output)
    if good:
        assert 'USB SCAN PASS' in output
        expected_reads = [0,0] if fault in ('superfloppy','gpt','extended','no_signature','out_of_bounds') else [0,0,2048,2048]
        if fault == 'data_stall': expected_reads.insert(0,0)
        assert reads == expected_reads, (fault,reads)
        assert phase == 'cbw'
    elif not limited:
        assert 'USB SCAN FAIL' in output
    else:
        assert not reads and 'sector test not run' in output
    print(f'PASS mps={mps} fault={fault}')
    return output

if __name__ == '__main__':
    binary = open(sys.argv[1],'rb').read()
    for size in (8,16,32,64):
        for fault in (None,'nak','duplicate','maxlun_stall','short_data','bad_tag','csw_fail','bulk_stall','disconnect','timeout','nak_forever','residue','changed_read','non512','cap16','superfloppy','gpt','extended','no_signature','out_of_bounds','data_stall','csw_stall'):
            run(binary,size,fault)
