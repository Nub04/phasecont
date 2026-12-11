#!/usr/bin/env bash
# Probe: run the bit-pin tests of the 1.0.0 fixes in one tree and keep every
# printed hash. usage: probe/run.sh <tree> <output file>
# CI=true makes the older pins print their hash instead of comparing it, and
# PIN_PRINT=1 makes the newer ones print all of theirs, so the output holds
# every hash whether the pinned constant matches on this machine or not.
set -uo pipefail
tree=$1 out=$2
cd "$tree" || exit 2
export CI=true PIN_PRINT=1
t() { cargo test --locked -q "$@" 2>&1; echo "[exit $? for: $*]"; }
{
  t -p pc-linalg --test lu_bits -- --nocapture --test-threads=1
  t -p pc-engine --lib -- --nocapture --test-threads=1 dense_bordered_lu_bits_match_base
  t -p pc-engine --test curve_cache_pin -- --nocapture --test-threads=1
  t -p pc-engine --test hopf_curve_pin -- --nocapture --test-threads=1
  t -p pc-engine --test aux_columns -- --nocapture --test-threads=1
  t -p pc-engine --test cycle_curve_bits -- --nocapture --test-threads=1
  t -p pc-engine --test cycle_normal_bits -- --nocapture --test-threads=1
  t -p pc-engine --test cycle_eval_reuse -- --nocapture --test-threads=1 outputs_are_bit_identical
  t -p pc-ffi --test run -- --nocapture --test-threads=1 pin_
} > "$out.raw"
# Drop what changes from run to run: thread ids, timings, build lines.
sed -E -e 's/ \([0-9]+\) panicked/ panicked/' -e 's/finished in [0-9.]+s//' \
  -e 's/\\/\//g' -e 's/ in [0-9.]+(m?s)$//' -e 's/[0-9]+ filtered out/N filtered out/' "$out.raw" |
  grep -v '^\s*$' |
  grep -vE '^\s*(Compiling|Finished|Running|Blocking|Downloaded|Downloading|Updating|Locking|warning|note:|-->|\||[0-9]+ \||= )' > "$out"
grep -cE '0x[0-9a-f]{8,}|[0-9]{12,}' "$out" | sed 's/^/hash lines: /'
