## Radxa CM3 target built without the module's picture (K325T_LINUXFB=0, top generic linux_pic false):
## the Makefile puts this section in place of the "module picture" section of
## qmtech-k325t-cm4-radxacm3-bus.xdc.  The design does not use bt_clk / bt_d; the lines of the
## module's BT.656 output (C12, A13 B15 B9 A8 A9 B14 A14 E18) and the parked lines stay inputs
## with a pull-down, so nothing on the bus is driven by the FPGA whatever the module outputs there.
set_property -dict {PACKAGE_PIN C12 IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports bt_clk]
set_property -dict {PACKAGE_PIN A13 IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[0]}]
set_property -dict {PACKAGE_PIN B15 IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[1]}]
set_property -dict {PACKAGE_PIN B9  IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[2]}]
set_property -dict {PACKAGE_PIN A8  IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[3]}]
set_property -dict {PACKAGE_PIN A9  IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[4]}]
set_property -dict {PACKAGE_PIN B14 IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[5]}]
set_property -dict {PACKAGE_PIN A14 IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[6]}]
set_property -dict {PACKAGE_PIN E18 IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[7]}]
set_property -dict {PACKAGE_PIN B11 IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[8]}]
set_property -dict {PACKAGE_PIN C18 IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[9]}]
set_property -dict {PACKAGE_PIN D18 IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[10]}]
set_property -dict {PACKAGE_PIN C11 IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[11]}]
set_property -dict {PACKAGE_PIN D10 IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[12]}]
set_property -dict {PACKAGE_PIN A10 IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[13]}]
set_property -dict {PACKAGE_PIN E10 IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[14]}]
set_property -dict {PACKAGE_PIN B10 IOSTANDARD LVCMOS33 PULLDOWN TRUE} [get_ports {bt_d[15]}]
