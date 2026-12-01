# Clock periods for the Gowin 1:4 PHY. Its internal clock-domain controls
# follow the GW5A-25 reference timing model. UART status crosses via two flops.
create_clock -name ddr_memory -period 5.000 [get_pins {memory/memory_pll/CLKOUT2}]
create_clock -name ddr_user -period 20.000 [get_pins {memory/controller/gw3_top/u_ddr_phy_top/fclkdiv/CLKOUT}]
set_clock_groups -asynchronous -group [get_clocks {ddr_memory}]
set_clock_groups -asynchronous -group [get_clocks {ddr_user}]
