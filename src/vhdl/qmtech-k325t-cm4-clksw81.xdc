## K325T clock switch, 81 MHz OVERCLOCKING EXPERIMENT (branch k325t-cpu81; Makefile K325T_CLKSW=1
## K325T_CPU_HZ=81000000): as qmtech-k325t-cm4-clksw.xdc, with the turbo clock = MMCM CLKOUT0 at
## 810 / 10 = 81 MHz.  The CPU domain does NOT meet setup timing at 81 MHz on a -1 part; these
## constraints describe the real clock so the report shows by how much.  cpu81 and clock81p (the
## pixel clock, CLKOUT2 /10) come from the same VCO with phase 0: synchronous, one full period.
create_generated_clock -name clock81c [get_pins clocks/mmcm_adv0/CLKOUT0]
create_generated_clock -name cpu40 -divide_by 1 \
  -source [get_pins cpuclk_mux.cpuclk_bufgmux/I0] [get_pins cpuclk_mux.cpuclk_bufgmux/O]
create_generated_clock -name cpu81 -divide_by 1 -add -master_clock clock81c \
  -source [get_pins cpuclk_mux.cpuclk_bufgmux/I1] [get_pins cpuclk_mux.cpuclk_bufgmux/O]
set_clock_groups -physically_exclusive -group [get_clocks cpu40] -group [get_clocks cpu81]
set_clock_groups -asynchronous -group [get_clocks clock162] -group [get_clocks {cpu40 cpu81 clock81c}]
set_clock_groups -asynchronous \
  -group [get_clocks -filter {NAME != vera_clk25} -include_generated_clocks {clock200 clock50}] \
  -group [get_clocks {cpu40 cpu81 clock81c}]
set_false_path -from [get_clocks {cpu40 cpu81}] -to [get_clocks clock60]
## The select (gs4510 cpu_fast, a cpuclock register) may change at any time (UG472, BUFGMUX_CTRL).
set_false_path -to [get_pins -of_objects [get_cells -hier -filter {NAME =~ *cpuclk_bufgmux*}] -filter {REF_PIN_NAME =~ S*}]
## VERA-compatible extension: its crossings to / from the switched CPU clocks, bounded as elsewhere
set_max_delay -datapath_only -from [get_clocks vera_clk25] -to [get_clocks {cpu40 cpu81}] 10.000
set_max_delay -datapath_only -from [get_clocks {cpu40 cpu81}] -to [get_clocks vera_clk25] 10.000
