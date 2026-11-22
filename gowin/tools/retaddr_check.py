#!/usr/bin/env python3
"""Return-address regression check for the 0-filled-screen fault, on a bus
trace captured with trigger "T 03D4 450F" (gowin/tools/retaddr_check.sh).

The trigger is the cursor update to row 4, column 5, just before the BIOS
prints the HD size: dispAX (F000:D818) then does int 10h, which pushes the
return address D81E to 0:03F6 and reads it back at iret. The failing build
reads back D81C and the int 10h repeats (the screen of '0's).

  retaddr_check.py TRACE        exit 0 = PASS

PASS needs: the trigger entry is OUT 03D4 <- 450F; the window has a D81E
push to the stack; every push of a dispAX return address (D81E, or D818
after its recursive call) that is read back inside the window reads back
unchanged, at least one of them; and the shadow check of the whole window
finds no mismatched byte. With an SD card the HD size has several digits,
dispAX recurses, and the pushes sit deeper in the stack than 0:03F6.
"""
import os
import re
import subprocess
import sys

ENT = re.compile(r"^E ([0-9A-F]{3}) ([0-9A-F]) ([0-9A-F]{6}) ([0-9A-F]{8})( \*)?")


def main():
    path = sys.argv[1]
    ents = []
    for line in open(path, errors="replace"):
        m = ENT.match(line)
        if m:
            ents.append((int(m.group(2), 16), int(m.group(3), 16), int(m.group(4), 16), bool(m.group(5))))
    fail = []
    trig = [i for i, e in enumerate(ents) if e[3]]
    if len(trig) != 1 or ents[trig[0]][:3] != (6, 0x0003D4, 0x450F):
        fail.append("trigger entry is not OUT 03D4 <- 450F (wrong trigger or no capture)")
    # every push of a dispAX return address (D81E after int 10h, D818 after the
    # recursive call) to a stack word in segment 0, and the next read of it;
    # with an SD card the HD size has several digits and the stack is deeper
    checked = 0
    for i, (t, a, d, _) in enumerate(ents):
        if t & 0xC != 0xC or a & 0xFFFFF > 0x3FF:
            continue
        w = a & 0xFFFFC
        for half, wm, val in ((1, 0xC, d >> 16), (0, 0x3, d & 0xFFFF)):
            if (a >> 20) & wm != wm or val not in (0xD81E, 0xD818):
                continue
            rd = next((k for k in range(i + 1, len(ents))
                       if ents[k][0] & 0xC in (0x8, 0xC) and ents[k][1] & 0xFFFFC == w), None)
            while rd is not None and ents[rd][0] & 0xC == 0xC and (ents[rd][1] >> 20) & wm == 0:
                rd = next((k for k in range(rd + 1, len(ents))
                           if ents[k][0] & 0xC in (0x8, 0xC) and ents[k][1] & 0xFFFFC == w), None)
            if rd is None or ents[rd][0] & 0xC == 0xC:
                continue		# not read back inside the window (or overwritten first)
            got = ents[rd][2] >> 16 if half else ents[rd][2] & 0xFFFF
            checked += 1
            print("push of %04X to 0:%04X at E %03X, read back at E %03X: %04X%s" % (
                val, w + 2 * half, i, rd, got, "" if got == val else "  <-- WRONG"))
            if got != val:
                fail.append("return address %04X at 0:%04X read back as %04X" % (val, w + 2 * half, got))
    if not any(e[0] & 0xC == 0xC and e[1] & 0xFFFFF <= 0x3FF and 0xD81E in (e[2] >> 16, e[2] & 0xFFFF) for e in ents):
        fail.append("no D81E push to the stack in the window")
    elif checked == 0:
        fail.append("no return-address push is read back inside the window")
    chk = os.path.join(os.path.dirname(os.path.abspath(__file__)), "shadow_check.py")
    sc = subprocess.run([sys.executable, chk, path, "5"], capture_output=True, text=True)
    print(sc.stdout.rstrip())
    if sc.returncode != 0:
        fail.append("shadow check found mismatched bytes")
    for f in fail:
        print("FAIL: " + f)
    print("PASS" if not fail else "FAIL")
    return 1 if fail else 0


if __name__ == "__main__":
    sys.exit(main())
