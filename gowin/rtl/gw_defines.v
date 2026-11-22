// Global Verilog defines for the Gowin builds. Gowin's Tcl has no
// command-line define option, so this file is added first and the define
// carries into the files compiled after it.
`define GW_SDRAM32

// Production trims (resource pass 1, Nov 21 2026; see gowin/AUDIT-HDMI-RESOURCES-20261121.txt).
// Next186-only DSP32 coprocessor not built; COM1 UART not built (no pins);
// port 0378h sound queue 512 deep instead of 4096 (DSS/Covox unchanged).
`define GW_NO_DSP32
`define GW_NO_COM1
`define GW_SNDFIFO_512
// Port 0378h: Covox bytes heard immediately, DSS queue heard while its driver
// polls 0379h, queue holds its last sample when empty (rtl/soundwave.v).
`define GW_COVOX_DIRECT

// Debug logic (gowin/nano20k: bus trace recorder, serial telemetry and
// commands, trace screens). Comment out for release builds.
`define GW_DEBUG
// On-screen debug strip (last OUT port/data, OUT count, CPU address along the
// bottom of the picture) and the marker square, with GW_DEBUG. Off by
// default: it caused HDMI speckles over the whole picture while its values
// changed every frame (SD activity), gone with it disabled (2026-11-14). The
// serial telemetry reports the same values.
// `define GW_HUD
