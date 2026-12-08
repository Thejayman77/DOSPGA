# BIOS assembler on the Mac (JWasm)

The Next186 BIOS (`186Code/BIOS/BIOS_Next186.asm`) was built with MASM 6
(`ml /AT`, `link16 /TINY`, see `makeit.bat`). On the Mac it's assembled with
JWasm, a MASM-compatible assembler, by `build_bios.sh`.

JWasm build, done once. The source and binary aren't in git:

    git clone https://github.com/Baron-von-Riedesel/JWasm.git tools/asm/jwasm-src
    cd tools/asm/jwasm-src && git checkout v2.20        # ac54827ff40b77ecd6e77ed0866a43fc60cd5fe1
    make -f GccUnix.mak inc_dirs="-Isrc/H -I../shim"    # compiles; its link step uses GNU ld flags
    cc build/GccUnixR/*.o -o build/GccUnixR/jwasm        # so link without -Map/-s
    mkdir -p ../bin && cp build/GccUnixR/jwasm ../bin/jwasm

`shim/malloc.h` exists because macOS has no `<malloc.h>`. Release v2.20 was
used rather than v2.21, which was only days old when this was set up
(2026-11-14).

Check (`build_bios.sh --check`): assembling the unchanged source gives the
shipped `BIOS_Next186.com` except for 6 bytes. Those are three `cmp reg8, reg8`
instructions (at BIOS D481, D628, D7A5), encoded by MASM as `38 /r` and by
JWasm as `3A /r` with the operands swapped in ModRM. They are the same
instruction, with the same flags and the same length. JWasm also warns about 6
text macros used before their definition, which changes no bytes. The original
binary stays in the repo as the reference.

## Cache bootstrap

`python3 tools/asm/build_bootstrap.py` regenerates `rtl/cache_bootload.mif`
from the LGPL-2.1-or-later `bootload_BIOS_SD/bootstrap.asm` using the same
JWasm installation. `--check` verifies the checked-in MIF without writing.
The assembler emits a 1280-byte COM image; its first 256 padding bytes are
removed to obtain the 1024-byte reset bootstrap. The remaining cache words
are explicitly zero-filled. One CMP uses explicit original encoding bytes
to reproduce the inherited MASM output exactly. All 4096 MIF words and the
four 2048-byte lanes consumed by the Gowin build match the previous image.
The MIF is emitted by our Python tool; it contains no vendor tool notice.
The full bootstrap license is in `docs/licenses/LGPL-2.1.txt`.
