create_clock -name clk -period 20.000 [get_ports {clk}]
create_generated_clock -name hdmi_reference -source [get_ports {clk}] -multiply_by 11 -divide_by 10 [get_pins {hdmi_output/reference_pll/pll/CLKOUT0}]
create_clock -name hdmi_serial -period 1.3468 [get_pins {hdmi_output/serial_pll/pll/CLKOUT0}]
create_generated_clock -name hdmi_pixel -source [get_pins {hdmi_output/serial_pll/pll/CLKOUT0}] -divide_by 5 [get_pins {hdmi_output/pixel_divider/CLKOUT}]

# PLL startup/reset and the synchronized status and mute signals cross these domains.
set_clock_groups -asynchronous -group [get_clocks {clk hdmi_reference}] -group [get_clocks {hdmi_serial hdmi_pixel}]
