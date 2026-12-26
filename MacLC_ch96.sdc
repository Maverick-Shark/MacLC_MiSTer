# MacLC.sdc CPU and pixel crossings, adapted to the nested board wrapper.
set_multicycle_path -setup -end 2 -from [get_keepers {*TG68KdotC_Kernel*}] -to [get_keepers {*TG68KdotC_Kernel*}]
set_multicycle_path -hold  -end 1 -from [get_keepers {*TG68KdotC_Kernel*}] -to [get_keepers {*TG68KdotC_Kernel*}]
set_multicycle_path -setup -end 2 -to [get_keepers {*periph_din_reg*}]
set_multicycle_path -hold  -end 1 -to [get_keepers {*periph_din_reg*}]
set_clock_groups -asynchronous -group [get_clocks {*|emu|pllv|*|divclk}]
set_false_path -to [get_keepers {*vmode_meta* *monid_meta* *tbyp_meta* *tsel_meta*}]
set_false_path -to [get_keepers {*vidrst_meta* *vbl_meta* *hbl_meta*}]
set_clock_groups -asynchronous -group [get_clocks {*|pll_psram|altera_pll_i|*|divclk}]
# Capture phase changes during calibration. The template checks placement
# of the pad registers separately after fitting.
set_false_path -from [get_clocks {*|pll_psram|altera_pll_i|*|counter[1].output_counter|divclk}]
