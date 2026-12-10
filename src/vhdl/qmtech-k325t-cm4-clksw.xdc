## K325T clock switch (Makefile K325T_CLKSW=1, top generic clk_switch): appended to the Radxa pin
## file.  The CPU domain is driven by a BUFGMUX_CTRL: I0 = clock41 (MMCM CLKOUT3, 40.5 MHz, selected
## after configuration), I1 = clock54 (MMCM CLKOUT0, 54 MHz).  Both come from the same VCO with phase
## 0, so each is synchronous to clock81p / clock27 / clock270 as in the 40.5 MHz and the 54 MHz
## builds, and asynchronous to clock162 / clock200 / clock50 as there.  On the multiplexer output one
## generated clock per input, physically exclusive (only one of them drives cpuclock at a time).
create_generated_clock -name clock54 [get_pins clocks/mmcm_adv0/CLKOUT0]
create_generated_clock -name cpu40 -divide_by 1 \
  -source [get_pins cpuclk_mux.cpuclk_bufgmux/I0] [get_pins cpuclk_mux.cpuclk_bufgmux/O]
create_generated_clock -name cpu54 -divide_by 1 -add -master_clock clock54 \
  -source [get_pins cpuclk_mux.cpuclk_bufgmux/I1] [get_pins cpuclk_mux.cpuclk_bufgmux/O]
set_clock_groups -physically_exclusive -group [get_clocks cpu40] -group [get_clocks cpu54]
set_clock_groups -asynchronous -group [get_clocks clock162] -group [get_clocks {cpu40 cpu54 clock54}]
set_clock_groups -asynchronous \
  -group [get_clocks -filter {NAME != vera_clk25} -include_generated_clocks {clock200 clock50}] \
  -group [get_clocks {cpu40 cpu54 clock54}]
set_false_path -from [get_clocks {cpu40 cpu54}] -to [get_clocks clock60]
## The select (gs4510 cpu_fast, a cpuclock register) may change at any time: UG472 (BUFGMUX_CTRL)
## "S can switch anytime without causing a glitch ... If S violates the Setup/Hold requirements, the
## output might pass the extra pulse, but it will not glitch."
set_false_path -to [get_pins -of_objects [get_cells -hier -filter {NAME =~ *cpuclk_bufgmux*}] -filter {REF_PIN_NAME =~ S*}]
## VERA-compatible extension: its crossings to / from the switched CPU clocks (created above, after the
## bounds at the end of qmtech-k325t-cm4.xdc were set) -- bounded the same way
set_max_delay -datapath_only -from [get_clocks vera_clk25] -to [get_clocks {cpu40 cpu54}] 10.000
set_max_delay -datapath_only -from [get_clocks {cpu40 cpu54}] -to [get_clocks vera_clk25] 10.000
