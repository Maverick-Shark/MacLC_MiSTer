#!/usr/bin/env bash
# Run upstream subsystem checks using Icarus. The SDRAM seam test covers DE10.
set -euo pipefail
cd "$(dirname "$0")/../../verilator"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
checkbench() {
    local bench=tb_$1
    shift
    iverilog -g2012 -DTB_NO_TRISTATE -I../rtl -s "$bench" -o "$work/$bench" "$bench.v" "$@"
    vvp "$work/$bench" | tee "$work/$bench.log"
    grep -q PASS "$work/$bench.log"
    if grep -qE 'FAIL|FATAL' "$work/$bench.log"; then exit 1; fi
}
checkbench fetch_cache ../rtl/fetch_cache.sv
checkbench ariel ../rtl/ariel_ramdac.sv
checkbench disk_swap ../rtl/{floppy_sd,mfm_write_decoder,floppy_track_decoder}.v ../rtl/floppy.v ../rtl/{mfm,floppy}_track_encoder.v
checkbench scsi_pf ../rtl/scsi.v
checkbench icache_seam ../rtl/sdram.v altddio_out_stub.v
checkbench pds_enet sim_ddr3.v ../rtl/pds/pds_enet.sv
