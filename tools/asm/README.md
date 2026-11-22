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
