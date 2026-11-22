# UART link check (FPGA side)

`tb_uart_link.v` runs `uart_dump` (telemetry TX, trace frozen so the ring
dump repeats, as on the board) and `uart_cmd` (command RX) on a 25.2 MHz
pclk, sends host bytes at 115200 baud and decodes the TX stream.
`run.sh` (full, ~9 min) / `run.sh short` (gap-checker self test, ~2 min);
exits non-zero unless every run prints PASS. Needs Icarus Verilog.

Why: on the board (2026-11-14/15, bitstream gowin/runs/20261114-l2-gao/ao_0.fs)
telemetry stopped after the host sent commands, and after a single CR
(gowin/runs/20261114-l2-gao/link/README.md). This test checks the RTL only.

## Results (saved in results/)

- `full_15s_2026-11-15.txt`: 15 s, lone CR at 5 s, "T 00E0 0E6F" / "P 020" /
  "R" at 10 s. TX continued throughout: phase bytes 27,999 / 35,687 / 40,446;
  dump headers at 1.50, 5.41, 9.32, 13.23 s (the one at 5.41 s starts 0.41 s
  after the CR); no bad stop bits; commands parsed (trig port 00E0 data 0E6F
  post 020), reset pulse seen, PLL settings untouched. The run was scored by
  an earlier checker revision (status-line threshold 8 per phase, wrong
  because status lines pause during dumps), hence its FAIL line; the output
  itself is the evidence. The current checker (>= 2 status lines, >= 1 dump
  per phase, no TX gap over 2 s including the silence after the last byte)
  was not rerun on the full test.
- `short_stall.txt` / `short_control.txt`: gap-checker validation, 3 s each,
  GAP 1 s: TX forced idle from 1.2 s -> longest gap 2.001 s, all of it after
  the last byte (detected); control -> 0.495 s. `run.sh short` with the
  current revision: both PASS, exit 0.

Conclusion: in RTL simulation the FPGA transmitter keeps sending through a
CR and those commands. The board's silence after a CR is not explained by
this and remains open.
