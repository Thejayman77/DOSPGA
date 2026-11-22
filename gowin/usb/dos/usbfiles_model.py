#!/usr/bin/env python3
"""Execute the actual 80186 COM against an independent packet/mailbox model.
Requires unicorn. This validates software, not the FPGA or a real USB drive.
Usage: python test_usbscan.py /path/to/USBSCAN.COM
"""
import struct
import sys
from unicorn import Uc, UC_ARCH_X86, UC_MODE_16, UC_HOOK_INSN, UC_HOOK_INTR, UC_HOOK_CODE
from unicorn.x86_const import *


def run(binary, mps=64, fault=None, disk=None, args="", existing=False, dos_fault=None, executor=None, media_state=None, bios_interrupt=None, stats=None, packet_trace=None):
    if media_state is None: media_state = {}
    shared_toggles = False
    host_toggles = [0, 0]
    model_generation = media_state.get('generation', 1)
    u = Uc(UC_ARCH_X86, UC_MODE_16)
    u.mem_map(0, 0x200000)
    u.mem_write(0x10100, binary)
    for r in (UC_X86_REG_CS, UC_X86_REG_DS, UC_X86_REG_ES, UC_X86_REG_SS):
        u.reg_write(r, 0x1000)
    u.reg_write(UC_X86_REG_SP, 0xfffe)
    u.reg_write(UC_X86_REG_EFLAGS, 0x202)  # DOS launches COM with timer IRQs enabled.
    u.mem_write(0x10080,bytes([len(args)])+args.encode()+b"\r")
    output_file = bytearray()
    deleted = False
    opened = False
    read_position = 0
    read_mode = False
    filename = None
    regs = [0]*8
    buf = bytearray(512)
    pointer = 0
    result = 0
    status = 0
    text = []
    exitcode = None
    pit_latch = 0
    pit_high = False
    ticks = 0
    csw_residue = 0
    data_zlp = False
    accepted = [0, 0]
    controls = []
    cbw = bytearray()
    stream = bytearray()
    write_lba = 0
    write_length = 0
    write_payload = bytearray()
    phase = 'cbw'
    bios_dirty = True
    driver_dirty = True
    driver_cap = media_state is None or media_state.get("driver_continuity", True)
    byte_pio = media_state is None or media_state.get("byte_pio", True)
    tag = 0
    opcode = 0
    reads = []
    csw_status = 0
    injected = False
    wire_errors = 0
    lost_out = None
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
    last_tx_crc = 0
    last_transaction = 0
    pin_armed = False
    pin_finished = False
    transaction_sequence = 0
    naks = duplicates = 0
    ident = bytes([0,0x80,0,1,31,0,0,0]) + b'TESTVEND' + b'USB TEST DEVICE ' + b'1.00'
    assert len(ident) == 36
    info = 1 | 5<<1 | 1<<16 | 2<<20 | mps<<24 | mps<<31 | mps<<38 | 1<<45 | 3<<53 | 1<<64

    def command():
        nonlocal shared_toggles, model_generation
        nonlocal pin_armed, pin_finished, last_tx_crc, data_zlp, csw_residue, ticks, result, status, phase, stream, naks, duplicates, tag, opcode, csw_status, injected, wire_errors, lost_out, bios_dirty, driver_dirty, fault, write_lba, write_length, write_payload
        if media_state is not None: fault = media_state.get("fault", fault)
        bios_dirty = True
        driver_dirty = True
        c = sum(w << (16*i) for i,w in enumerate(regs))
        if model_generation != media_state.get('generation', 1):
            model_generation = media_state.get('generation', 1)
            accepted[:] = [0, 0]; host_toggles[:] = [0, 0]
            phase = 'cbw'; stream.clear(); cbw.clear(); lost_out = None
        op = c & 3
        if shared_toggles and op in (1, 2):
            c = (c & ~(1 << 13)) | (host_toggles[0 if op == 1 else 1] << 13)
        if stats is not None:
            key = ("control", "bulk_in", "bulk_out", "metadata")[op]
            stats[key] = stats.get(key, 0) + 1
        count = (c >> 32) & 65535
        offset = (c >> 22) & 1023
        result = 0
        status = 2
        if op == 3 and count in (76, 77) and (c >> 48) & 65535 == 0x4352:
            if count == 76:
                shared_toggles = True
                result = 0xa501
            elif c >> 112 != media_state.get('generation', 1):
                result = 0x180000
            elif fault == 'recovery_fail':
                result = 0x190000
            else:
                media_state['generation'] = media_state.get('generation', 1) + 2
                media_state['port_resets'] = media_state.get('port_resets', 0) + 1
                accepted[:] = [0, 0]; host_toggles[:] = [0, 0]
                phase = 'cbw'; stream.clear(); cbw.clear(); lost_out = None
                if media_state.get('on_port_reset'): media_state['on_port_reset']()
            return
        if op == 3 and 73 <= count <= 75 and (c>>48)&65535 == 0x4352:
            if fault=='pin_unsupported':result=0x180000
            elif count==73:pin_armed=True;pin_finished=False
            elif count==75:result=(0xa900 if media_state and media_state.get('pin_segments') and fault!='pin_legacy' else 0xa800) | (4 if pin_finished else 1 if pin_armed else 0)
            else:
                index=(c>>64)&65535
                result=(index^0x5a5a) if pin_finished and index<1024 else 0x180000
            return
        if op == 2 and count == 64 and pin_armed:
            pin_armed=False;pin_finished=True
        if op == 3 and 66 <= count <= 72 and (c>>48)&65535 == 0x4352:
            result = 0x180000 if (fault == 'transaction_unsupported' or (fault=='response_unsupported' and count==72)) else (last_transaction >> (16*(count-66))) & 65535
            return
        if op == 3 and count == 65 and (c>>48)&65535 == 0x4352:
            result=0x180000 if fault=='tx_trace_unsupported' else last_tx_crc ^ (1 if fault=='tx_wire_bad' else 0)
            return
        if op == 2:
            last_tx_crc=0xffff
            for octet in buf[:count]:
                last_tx_crc ^= octet
                for _ in range(8):last_tx_crc=(last_tx_crc>>1)^ (0xa001 if last_tx_crc&1 else 0)
        if op == 3:
            assert count == 10 and offset == 0
            snapshot = info
            if media_state is not None:
                snapshot = (snapshot & ~((0xffff << 64) | 1)) | (media_state.get('generation', 1) << 64) | int(media_state.get('ready', True))
            buf[:10] = snapshot.to_bytes(10, 'little')
            result = 10
            return
        assert (c >> 2) & 127 == 5
        expected_generation = media_state.get('generation', 1) if media_state is not None else 1
        if c >> 112 != expected_generation or (media_state is not None and not media_state.get('ready', True)):
            result = 0x180000
            return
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
            if media_state is not None and media_state.get('control_failures', 0):
                media_state['control_failures'] -= 1
                media_state['failed_controls'] = media_state.get('failed_controls', 0) + 1
                if media_state.get('replace_on_failure'):
                    media_state['generation'] = 2
                result = 0x190000
                return
            if fault == 'recovery_fail' and req == 0xff21 and len(controls)>4:
                result = 0x190000
                return
            if req == 0x0082:
                assert val == 0 and index in (0x81, 2) and count == 2
                buf[:2] = bytes([int(fault in ('write_stall', 'data_stall', 'csw_stall')),0])
                result = 2
                return
            if req == 0xff21:
                assert val == index == count == 0
                phase = 'cbw'
                stream.clear()
                cbw.clear()
            elif req == 0x0102:
                assert val == count == 0 and index in (0x81,2)
                accepted[0 if index == 0x81 else 1] = 0
                host_toggles[0 if index == 0x81 else 1] = 0
            else:
                assert req == 0xfea1 and val == index == 0 and count == 1
                if fault == 'maxlun_stall':
                    result = 0x1e0000
                else:
                    buf[0] = 0
                    result = 1
            return
        if fault in ('response_timeout','recovery_fail'):
            wire_errors += 1
            result = 0x190000
            return
        direction = 0 if op == 1 else 1
        assert (c >> 9) & 15 == (1 if direction == 0 else 2)
        if lost_out is not None:
            old_toggle, old_payload = lost_out
            assert direction == 1 and (c >> 13) & 1 == old_toggle
            assert bytes(buf[:count]) == old_payload, 'OUT retry changed payload'
            assert accepted[1] == (old_toggle ^ 1)
            lost_out = None
            result = count  # Device ACKs the duplicate without consuming it again.
            return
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
        # Lose one response or reject its CRC midway through READ(10), without
        # accepting the packet or changing the device's toggle/data position.
        if fault in ('data_timeout_once','data_crc_once') and direction == 0 and phase == 'data' and opcode == 0x28 and len(stream) < 512 and not injected:
            injected = True
            result = (0x19 if fault == 'data_timeout_once' else 0x12) << 16
            return
        if fault == 'data_timeout_persistent' and direction == 0 and phase == 'data' and opcode == 0x28 and len(stream) < 512:
            wire_errors += 1
            result = 0x190000
            return
        # Test-controlled rejected packet: no consumption or toggle advance.
        inj = media_state.get('packet_inject')
        if inj and direction == inj.get('direction', 0) and phase == inj.get('phase', 'data') and opcode == inj.get('opcode', 0x28) and len(stream) <= inj.get('remaining', 448) and inj['left']:
            inj['left'] -= 1
            result = inj['code'] << 16
            return
        if fault == 'out_timeout_once' and direction == 1 and not injected:
            injected = True
            result = 0x190000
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
        if fault == 'slow_write_packets' and phase == 'write':
            ticks += 70000  # 70 BIOS ticks per packet; each packet succeeds
        if fault in ('long_sync','sync_never') and phase == 'status' and opcode == 0x35:
            if naks < 100 or fault == 'sync_never':
                naks += 1
                ticks += 2000
                result = 0x1000000
                return
        if fault in ('write_csw_silent','write_csw_never','write_csw_crc') and phase == 'status' and opcode == 0x2a and direction == 0:
            if naks < 100 or fault != 'write_csw_silent':
                naks += 1
                ticks += 2000
                result = (0x12 if fault == 'write_csw_crc' else 0x19) << 16
                return
        if phase == 'write' and direction == 1 and fault == 'write_nak_once' and not injected:
            injected = True
            result = 0x1000000
            return
        if phase == 'write' and direction == 1 and fault == 'write_stall':
            phase = 'status'
            stream = bytearray(b'USBS' + struct.pack('<II', tag, write_length - len(write_payload)) + b'\x01')
            result = 0x1e0000
            return
        if phase == 'write' and direction == 1 and fault == 'write_timeout':
            result = 0x190000
            return
        # Explicit fault model for the prefix diagnostic. An ordinary receiver
        # stalls excess OUT after its declared data length; the discard model
        # ACKs/toggles a selected packet without adding it to the sector buffer.
        if (direction == 1 and phase == 'status' and opcode == 0x2a and
                media_state and media_state.get('prefix_experiment')):
            result = 0x1e0000
            return
        accepted[direction] ^= 1
        if (direction == 1 and phase == 'write' and media_state and
                media_state.get('discard_write_packets', 0)):
            media_state['discard_write_packets'] -= 1
            result = count
            return
        if direction == 1 and phase == 'write':
            write_payload.extend(buf[:count])
            assert len(write_payload) <= write_length
            result = count
            if media_state is not None and media_state.get('on_write_packet'):
                media_state['on_write_packet'](len(write_payload))
            if len(write_payload) == write_length:
                if fault not in ('write_protect','sense_descriptor','sense_short','sense_bad_format','sense_fail'):
                    disk.write(write_lba, bytes(write_payload))
                if media_state is not None and media_state.get('on_write'):
                    media_state['on_write'](write_lba)
                phase = 'status'
                stream = bytearray(b'USBS'+struct.pack('<II',tag+int(fault=='write_bad_tag'),int(fault=='write_residue'))+bytes([1 if fault in ('write_protect','sense_descriptor','sense_short','sense_bad_format','sense_fail') else 2 if fault=='write_phase_error' else 0]))
            if (fault == 'write_ack_lost' or (fault == 'write_ack_lost_last' and len(write_payload)==write_length)) and not injected:
                injected = True
                lost_out = ((c >> 13) & 1, bytes(buf[:count]))
                result = 0x190000
            return
        if direction == 1:
            assert phase == 'cbw'
            cbw.extend(buf[:count])
            assert len(cbw) <= 31
            if len(cbw) == 31:
                assert cbw[:4] == b'USBC' and cbw[13] == 0
                assert cbw[12] == (0 if cbw[15] in (0x2a,0x35) else 0x80)
                tag_new, length = struct.unpack_from('<II',cbw,4)
                # Tags identify a CBW/CSW pair; a freshly loaded client may
                # restart its counter after reset recovery. Echo the tag below.
                tag = tag_new
                opcode = cbw[15]
                if stats is not None:
                    key = "scsi_%02x" % opcode
                    stats[key] = stats.get(key, 0) + 1
                assert opcode in (0x12,0x25,0x28,3,0x2a,0x35,0x1a,0x5a), ('unexpected/write opcode',opcode)
                csw_residue = 0
                csw_status = 1 if fault == 'csw_fail' and opcode != 3 else 0
                if opcode == 0x2a:
                    assert disk is not None and hasattr(disk,'write'), 'writes require an explicit disposable disk'
                    write_lba = struct.unpack_from('>I',cbw,17)[0]
                    blocks = struct.unpack_from('>H',cbw,22)[0]
                    assert blocks == 1 and length == 512 and cbw[14] == 10
                    assert write_lba <= disk.last
                    write_length = length
                    write_payload = bytearray()
                    phase = 'write'
                    cbw.clear()
                    result = count
                    return
                elif opcode == 0x35:
                    assert length == 0 and cbw[14] == 10 and cbw[16:25] == bytes(9)
                    phase = 'status'
                    sync_failed = fault in ('sync_fail','sync_unsupported') or (fault == 'sync_after_write_fail' and bool(getattr(disk,'writes',[])))
                    stream = bytearray(b'USBS'+struct.pack('<II',tag,0)+bytes([int(sync_failed)]))
                    if media_state is not None and media_state.get('on_sync'):
                        media_state['on_sync']()
                    cbw.clear()
                    result = count
                    return
                elif opcode in (0x1a,0x5a):
                    cache_query=cbw[17]==8
                    assert length == (64 if cache_query else 4 if opcode==0x1a else 8)
                    assert cbw[16]==(8 if cache_query else 0) and cbw[17] in (0,8,0x3f)
                    payload = bytearray([3,0,0,0] if opcode==0x1a else [0,6,0,0,0,0,0,0])
                    if cache_query:
                        cache_mode=(media_state or {}).get('cache_mode','missing')
                        if cache_mode in ('disabled','enabled','malformed','mode10_only','truncated','bad_length','descriptors','subpage'):
                            payload+=bytes([8,18,4 if cache_mode=='enabled' else 0])+bytes(17)
                            if opcode==0x1a:payload[0]=len(payload)-1
                            else:struct.pack_into('>H',payload,0,len(payload)-2)
                            if cache_mode=='malformed':payload[-20]=9
                            if cache_mode=='bad_length':payload[-19]=19
                            if cache_mode=='subpage':payload[-20]=0x48
                            if cache_mode=='descriptors':payload[3 if opcode==0x1a else 7]=8
                            if cache_mode=='truncated':payload=payload[:-1]
                        if cache_mode=='unsupported' or (cache_mode=='mode10_only' and opcode==0x1a):csw_status=1
                    if fault in ('mode6_unsupported','mode6_unsupported_protected','mode_both_unsupported') and (opcode==0x1a or fault=='mode_both_unsupported'):
                        csw_status=1
                    if fault in ('mode_page0','mode10_page0') and (cbw[17]==0x3f or (fault=='mode10_page0' and opcode==0x1a)):
                        csw_status=1
                    if fault in ('mode_protect','mode6_unsupported_protected'):payload[2 if opcode==0x1a else 3]=0x80
                    if fault=='mode_bad_header':payload[0:2]=bytes(2)
                    csw_residue=length-len(payload)
                    if media_state is not None and media_state.get('on_mode'):media_state['on_mode']()
                elif opcode == 0x12:
                    assert length == 36 and cbw[14] == 6
                    payload = ident
                elif opcode == 0x25:
                    assert length == 8 and cbw[14] == 10
                    payload = struct.pack('>II',0xffffffff if fault == 'cap16' else (disk.last if disk else 65535),4096 if fault == 'non512' else 512)
                elif opcode == 3:
                    assert length == 18
                    key,asc=(7,0x27) if fault in ('write_protect','sense_descriptor','sense_short','sense_bad_format','sense_fail') else (5,0x20) if fault in ('sync_unsupported','mode6_unsupported','mode6_unsupported_protected','mode_both_unsupported','mode_page0','mode10_page0') else (6,0x29)
                    payload = bytes([0x70,0,key,0,0,0,0,10,0,0,0,0,asc,0,0,0,0,0])
                    if fault=='sense_descriptor':payload=bytes([0x72,key,asc,0,0,0,0,0])
                    if fault=='sense_short':payload=payload[:8]
                    if fault=='sense_bad_format':payload=bytes([0x74])+payload[1:]
                    if fault=='sense_fail':csw_status=1
                    csw_residue=length-len(payload)
                else:
                    lba = struct.unpack_from('>I',cbw,17)[0]
                    blocks = struct.unpack_from('>H',cbw,22)[0]
                    assert 1 <= blocks <= 8 and length == blocks*512
                    assert 0 <= lba and lba+blocks-1 <= (disk.last if disk else 65535), ('out of bounds',lba,blocks)
                    parts = []
                    for block_lba in range(lba,lba+blocks):
                        reads.append(block_lba)
                        if media_state is not None and media_state.get('on_read'):
                            media_state['on_read'](block_lba, len(reads))
                        parts.append(bytes(disk.read(block_lba) if disk else sector if block_lba == 0 else boot))
                    payload = b''.join(parts)
                    if fault == 'write_verify_bad' and getattr(disk,'writes',[]):payload=bytes([payload[0]^1])+payload[1:]
                    if fault == 'changed_read' and len(reads) == 2:
                        payload = bytes([payload[0]^1])+payload[1:]
                data_zlp = len(payload)<length and len(payload)%mps==0
                phase = 'data'
                stream = bytearray(payload if fault != 'short_data' else payload[:4])
                cbw.clear()
            result = count
            if fault == 'out_ack_lost' and not injected:
                injected = True
                lost_out = ((c >> 13) & 1, bytes(buf[:count]))
                result = media_state.get('lost_ack_code', 0x19) << 16
        else:
            assert phase in ('data','status')
            n = min(count,len(stream))
            buf[:n] = stream[:n]
            del stream[:n]
            result = n
            if not stream:
                if phase == 'data':
                    if data_zlp and n:
                        data_zlp=False
                        return
                    phase = 'status'
                    stream = bytearray(b'USBS'+struct.pack('<II',tag+1 if fault == 'bad_tag' else tag,1 if fault == 'residue' else csw_residue)+bytes([csw_status]))
                else:
                    phase = 'cbw'

    def out(uc, port, size, value, data):
        nonlocal last_transaction, transaction_sequence, pointer,status,bios_dirty,driver_dirty,pit_latch,pit_high
        if port == 0x43:
            assert size == 1 and value == 0
            pit_latch = 0xffff if media_state and media_state.get('pit_frozen') else (0xffff-ticks*61)&65535
            pit_high = False
            return
        assert (size == 2 or (size == 1 and port == 0x278 and byte_pio)) and 0x260 <= port <= 0x27e and port % 2 == 0
        if port < 0x270:
            regs[(port-0x260)//2] = value
        elif port == 0x270:
            if value & 1:
                before = bytes(buf)
                submitted = sum(w << (16*i) for i,w in enumerate(regs))
                if shared_toggles and submitted & 3 in (1, 2):
                    submitted = (submitted & ~(1 << 13)) | (host_toggles[0 if submitted & 3 == 1 else 1] << 13)
                command()
                if shared_toggles and submitted & 3 in (1, 2) and result >> 16 == 0 and not status & 1:
                    host_toggles[0 if submitted & 3 == 1 else 1] ^= 1
                if submitted & 3 == 2:
                    # Synthetic software model fields; hardware capture is tested in RTL.
                    transaction_sequence = (transaction_sequence+1)&65535
                    token = ((submitted>>2)&127) | (((submitted>>9)&15)<<7)
                    crc5 = 31
                    for bit in range(11):
                        crc5 = (crc5>>1) ^ (0x14 if (crc5 ^ (token>>bit))&1 else 0)
                    token |= (crc5 ^ 31)<<11
                    response = 0x5a if result>>16 == 0x100 else 0x1e if result>>16 == 0x1e else 0 if result>>16 == 0x19 else 0xd2
                    flags = 0xbf if response == 0 else 0x7f
                    last_transaction = (0xe1 | token<<8 | (0x4b if submitted & (1<<13) else 0xc3)<<24 |
                        ((submitted>>32)&65535)<<32 | last_tx_crc<<48 | response<<64 | flags<<72 | transaction_sequence<<80 | (2 if fault=='transaction_bad_response' else 0 if response==0 else 1)<<96)
                if packet_trace is not None:
                    packet_trace.append((submitted, before, result, bytes(buf)))
            elif value & 2:
                status = 0
        elif port == 0x27e:
            if (media_state is None or media_state.get('continuity', True)) and value == 0xb105 and not status & 1:
                bios_dirty = False
                driver_dirty = True
            elif driver_cap and value == 0xd105 and not status & 1:
                driver_dirty = False
                bios_dirty = True
        elif port == 0x276:
            pointer = value & 511
        elif port == 0x278:
            buf[pointer] = value & 255
            pointer = (pointer+1) & 511
        else:
            raise AssertionError(('unexpected OUT',hex(port)))

    def inp(uc, port, size, data):
        nonlocal pointer,bios_dirty,driver_dirty,phase,pit_high
        if port == 0x40:
            assert size == 1
            v = (pit_latch >> (8 if pit_high else 0)) & 255
            pit_high = not pit_high
            return v
        assert size == 2 or (size == 1 and port == 0x278 and byte_pio)
        if port == 0x27e:
            # A second client completes a command using the shared hardware
            # toggles; the first client's local copies are now stale.
            if media_state is not None and media_state.get('external_use'):
                media_state['external_use'] = False
                bios_dirty = True
                driver_dirty = True
                if shared_toggles:
                    accepted[:] = [accepted[0] ^ 1, accepted[1] ^ 1]
                    host_toggles[:] = accepted
                else:
                    accepted[:] = [0,0]
                phase = 'cbw';stream.clear();cbw.clear()
            return (0x8000 | (0x4000 if byte_pio else 0) | (0x2000 | int(driver_dirty)<<1 if driver_cap else 0) | int(bios_dirty)) if media_state is None or media_state.get('continuity', True) else 0
        if port == 0x27a: return media_state.get("version",1) if media_state is not None else 1
        if port == 0x270: return status
        if port == 0x272: return result & 65535
        if port == 0x274: return result >> 16
        if port == 0x278:
            v = buf[pointer]
            if fault == 'tx_verify_corrupt' and phase == 'write' and pointer == 0:v ^= 1
            pointer = (pointer+1)&511
            return v
        raise AssertionError(('unexpected IN',hex(port)))

    def intr(uc, number, data):
        nonlocal exitcode, deleted, opened, filename, read_position, read_mode
        if bios_interrupt is not None:
            return bios_interrupt(uc, number)
        assert number == 0x21
        ax = uc.reg_read(UC_X86_REG_AX)
        if ax >> 8 in (0x5b,0x40,0x3e,0x41,0x3d,0x3f):
            flags = uc.reg_read(UC_X86_REG_EFLAGS) & ~1
            a = uc.reg_read(UC_X86_REG_DS)*16+uc.reg_read(UC_X86_REG_DX)
            if ax >> 8 == 0x5b:
                filename = bytes(uc.mem_read(a,64)).split(b'\0',1)[0].decode()
                assert filename.startswith('C:\\') and not opened
                if existing:
                    flags |= 1
                    uc.reg_write(UC_X86_REG_AX,80)
                else:
                    opened = True
                    uc.reg_write(UC_X86_REG_AX,5)
            elif ax >> 8 == 0x3d:
                assert not opened and ax == 0x3d00
                assert bytes(uc.mem_read(a,64)).split(b'\0',1)[0].decode() == filename
                if dos_fault == 'reopen':
                    flags |= 1
                else:
                    opened = True
                    read_mode = True
                    read_position = 0
                    if dos_fault == 'corrupt': output_file[600] ^= 1
                    if dos_fault == 'truncate': del output_file[-1:]
                    if dos_fault == 'extend': output_file.extend(b'X')
                    uc.reg_write(UC_X86_REG_AX,5)
            elif ax >> 8 == 0x3f:
                assert opened and read_mode and uc.reg_read(UC_X86_REG_BX) == 5
                n = uc.reg_read(UC_X86_REG_CX)
                if dos_fault == 'short_reads': n = min(n,73)
                payload = bytes(output_file[read_position:read_position+n])
                if dos_fault == 'read_error': flags |= 1
                else:
                    uc.mem_write(a,payload)
                    read_position += len(payload)
                    uc.reg_write(UC_X86_REG_AX,len(payload))
            elif ax >> 8 == 0x40:
                assert opened and uc.reg_read(UC_X86_REG_BX) == 5
                n = uc.reg_read(UC_X86_REG_CX)
                if dos_fault == 'full': n //= 2
                output_file.extend(uc.mem_read(a,n))
                uc.reg_write(UC_X86_REG_AX,n)
            elif ax >> 8 == 0x3e:
                assert opened
                if dos_fault == 'close_read' and read_mode: flags |= 1
                else: opened = False
            else:
                assert filename is not None
                deleted = True
                output_file.clear()
            uc.reg_write(UC_X86_REG_EFLAGS,flags)
        elif ax >> 8 == 9:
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
        if stats is not None: stats["instructions"] = stats.get("instructions", 0) + 1
        if uc.reg_read(UC_X86_REG_EFLAGS)&0x200:
            uc.mem_write(0x46c,struct.pack('<I', ((ticks//1000)+(media_state or {}).get('tick_origin',0))%0x1800b0))

    u.hook_add(UC_HOOK_INSN, inp, None, 1, 0, UC_X86_INS_IN)
    u.hook_add(UC_HOOK_INSN, out, None, 1, 0, UC_X86_INS_OUT)
    u.hook_add(UC_HOOK_INTR, intr)
    u.hook_add(UC_HOOK_CODE, clock)
    if executor is not None:
        return executor(u)
    u.emu_start(0x10100, 0x20000, count=15000000)
    assert exitcode is not None, 'program failed to terminate'
    if fault in ('response_timeout','data_timeout_persistent'):
        assert wire_errors == 4, ('unbounded/wrong retry count', wire_errors)
        if shared_toggles:
            assert media_state.get('port_resets', 0) >= 1 and all(c[0] != 0xff21 for c in controls), controls
        else:
            assert controls[-3:] == [(0xff21,0,0,0),(0x0102,0,0x81,0),(0x0102,0,2,0)], controls
        assert phase == 'cbw' and not stream and accepted == [0,0]
    if fault == 'recovery_fail':
        assert wire_errors == 4
        assert 'USB reset recovery unavailable/failed' in ''.join(text)
    if fault == 'out_ack_lost':
        assert injected and lost_out is None
    if disk is not None:
        return exitcode, ''.join(text), bytes(output_file), deleted, reads, filename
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

