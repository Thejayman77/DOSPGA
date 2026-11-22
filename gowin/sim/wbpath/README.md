# P1/P2/W diagnostic validation

`run.sh` runs the short unit tests. An optional first argument is a raw edge
trace produced by `+WBPATH_TRACE=filename` in the system simulation; six replay
cases check actual concurrent cache/controller traffic. Replay injections alter
observation values, not the functional SoC.

The checker checks every cache write-back, not just a preselected address:

* kind 1: P1 and P2 disagree. W/expected fields are zero (not yet known).
* kind 2: W differs from `{P2.upper,P1.lower}`.
* kind 3: a fully covered phase-3 line differs from the expected pattern at
  P1, P2 or W. Equal wrong P1/P2 does not establish a stored-cell fault; repeatable
  read/address errors remain possible.

A simultaneous pair discrepancy takes precedence over a delivery/pattern one.
Address and beat are taken from the accepted SDRAM transaction and validated
sample sequence. An intervening write, missing sample, wrong index or queue
overflow sets anomaly, rather than treating an ambiguous sample as a data error.
Source taps register data, valid, index and safety together. Safety covers writes
on the RAM-read edge and observation edge, plus intervening writes.

Pattern coverage observes ascending CPU half-word writes, combines byte masks,
and tolerates repeated enables for the current/just-completed word. It does not
count a line complete until all its bytes have been written. A skipped/backward
write disables pattern coverage for that iteration. The two iteration-0 sentinel
overwrites qualify independently. Metadata is latched at transaction acceptance;
a non-cache write in the region poisons pattern qualification for that generation.
These assumptions are diagnostic-BIOS specific. Generic comparisons need none.

`WBPATH=1 WBCHECK=1 RAMCLR=1 BUILD=<saved-init-folder> JOBS=2
SIM_OBJ=<new-output-folder> SDARGS=+WBPATH_STOP_AFTER_TWO
zsh gowin/sim/run_nano20k_verilator.sh 4000000000`

The clean system test requires 1024/1024 pattern-qualified line write-backs at
each before-verify marker, checks all P/W pairs, and stops at the third phase-3
start (two complete iterations). No board build should use a clean-system
result with missing init files, an uncovered iteration, or an anomaly.

## Readout

The first data discrepancy or anomaly independently latches a cyan four-row
snapshot. If none occurred, external failure freeze produces a drained snapshot.
Rows, four 16-bit words each:

1. status, line bit16, line low16, beat
2. P1 high/low, P2 high/low
3. W high/low, expected high/low
4. generic compared count high/low, pattern-qualified count high/low

Status: bit15 present,14 closed,13 drained,12 anomaly,11 pair mismatch,
10 delivery mismatch,9 first record valid,8:6 kind,3:0 queue high-water mark.
An early discrepancy snapshot need not be drained; it records the first event.
A snapshot without first-valid and with anomaly is invalid for data attribution.
Readout is also at E4 selectors 9000..900F. LED4 retains the existing SDRAM CRC
meaning. The existing yellow report and lane-2 P/W tracker remain unchanged.

No memory controls or CPU enables depend on this passive diagnostic.


## Raw port-A variant

`WBRAW=1 WBPATH=1` moves P1/P2 from the forwarded `cache_QA` to the four
RAMs' concatenated `ram_qa` outputs. W and all checker rules stay unchanged.
This is a measurement-point change, not a memory-interface fix. A kind2
failure now includes the forwarding/output path between raw P and W. Equal
wrong raw P1/P2 still does not distinguish storage from a repeated wrong read
or address. The prior forwarded-P build is preserved for comparison.

`tb_rawtap.v` checks all-lane mapping, repeated reads, a deliberately wrong
forwarding selection (raw remains correct), and corrupted stored data (raw
and forwarded outputs both wrong). Compile it with the saved gw_init.v and
actual gw_ram.v. With GW_WBRAW, the system test also asserts raw==forwarded
on every clean write-back read and reports nonzero sample coverage.
