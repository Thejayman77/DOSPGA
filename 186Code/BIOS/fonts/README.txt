DOSPGA font assets

8x8 BIOS graphics/CGA tables: Unscii regular, upstream commit
257b4dfeb50651510fe8b9cf4f151a148a4490e4
https://github.com/viznut/unscii
Author: Ville-Matias Heikkila (Viznut).
Upstream explicitly dedicates this variant to public domain/CC0; see
unscii/README.md and unscii/src/unscii.txt. The included hex is unchanged.
The 16-full variant and Unifont data are NOT included or used.
Upstream documents classic-computer fonts as design references.
Four missing mappings use CC0 supplements: three original geometric drawings
and a mirrored Unscii not sign, documented in supplements.hex;
no inherited IBM glyph bytes are used as fallback. Cell zero is blank.
License text: CC0-1.0.txt. The source and upstream assembler are retained.

8x16 DOS text font (rtl/font.mif): tangLoader Console, derived from
Terminus 4.49.1 ter-u16n.bdf, under OFL-1.1. Source and license reside in the
paired tangLoader tree at fabric/osd/terminus/. A copy of the OFL is also
included here as TERMINUS-OFL.txt for standalone source distribution.
Unlike the loader font,
DOS retains the smiley at CP437 code 1; it is not a menu divider.

Regenerate from the DOSPGA repository:
  python3 tools/build_fonts.py --platform ../tangLoader
Verify without writing: add --check.
The platform revision must match the source manifest for a release build.
CGA table: 128 glyphs / 1024 bytes. Graphics: 256 glyphs / 2048 bytes.
Font MIF: 256 glyphs / 4096 bytes. BIOS interfaces and offsets unchanged.

Only source files used by the regular variant are retained. Unused patch
fonts (including historical machine reference fonts) are omitted. Running
perl assemble.pl in unscii/ regenerates unscii-8.hex byte-identically.
