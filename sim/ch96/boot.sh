#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=${1:-$(mktemp -d)}
mkdir -p "$work"
work=$(cd "$work" && pwd)
if [ "$#" = 0 ]; then trap 'rm -rf -- "$work"' EXIT; fi
# PS2DIV=0. Bring the disabled PS/2 block's declarations into scope.
sed '/wire        io_strobe=/i\
reg kbd_we, kbd_rd, mouse_we, mouse_rd;\
reg [7:0] kbd_data, mouse_data;\
wire [8:0] kbd_data_host, mouse_data_host;' template/sys/hps_io.sv > "$work/hps_io.sv"
# Verilator requires a constant array for the keyboard lookup table.
sed 's/^wire \[9:0\] code/localparam [9:0] code/' rtl/ps2_kbd.sv > "$work/keys.sv"
printf '`define BUILD_DATE "000000"\n' > "$work/build_id.v"
# Quartus infers static registers here. Verilator 5.032 otherwise
# reinitializes the monitor divider and quiet timer on every clock.
sed -e 's@verilator/@See verilator/@' \
    -e '/begin : pix_reconfig/{h;d;}' -e '/reg \[2:0\]  state = 0;/G' \
    MacLC.sv > "$work/MacLC.sv"
# Use the same short one-second timer as the upstream simulator by default.
# Keep all other logic, including the FPGA startup delay, in hardware mode.
sed "s/22'd4062499/22'd${ONESEC_PERIOD:-8192}/" rtl/egret/egret_wrapper.sv > "$work/egret_wrapper.sv"
mapfile -t rtl < <(tr -d '\r"' < files.qip | awk '$3 ~ /^(SYSTEMVERILOG_FILE|VERILOG_FILE)$/ && $4 !~ /sdram.v|ps2_kbd|pll_video|MacLC.sv|egret_wrapper.sv/ {print $4}')
verilator --cc --exe --build -j 1 --output-split 999999 --output-split-cfuncs 999999 \
    -O2 --top-module boot --Mdir "$work/obj" -Wno-fatal -Wno-BLKANDNBLK \
    -Wno-PROCASSWIRE -Wno-PINMISSING -Wno-WIDTH -Wno-TIMESCALEMOD \
    -I"$work" -I"$PWD" -Irtl -DMISTER_CHAMELEON96 \
    -Irtl/tg68k -Irtl/uart -Irtl/egret -DUSE_ASC_AUDIO \
    sim/ch96/boot.sv rtl/ch96/lc_memory.sv rtl/tg68k/{TG68KdotC_Kernel,tg68k}.v \
    "$work"/{hps_io.sv,keys.sv,MacLC.sv,egret_wrapper.sv} "${rtl[@]}" template/sys/{math,video_freak,mt32pi}.sv \
    "$PWD/sim/ch96/boot.cpp"
"$work/obj/Vboot"
"$work/obj/Vboot" expanded
