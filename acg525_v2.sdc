# The board oscillator is 50 MHz, so its period is 20 ns.
create_clock -name clk -period 20.000 [get_ports {clk}]

# PLL chain: 55 MHz reference, 742.5 MHz serializer, 148.5 MHz pixel clock.
create_generated_clock -name hdmi_reference -source [get_ports {clk}] -multiply_by 11 -divide_by 10 [get_pins {hdmi_output/reference_pll/pll/CLKOUT0}]
create_clock -name hdmi_serial -period 1.3468 [get_pins {hdmi_output/serial_pll/pll/CLKOUT0}]
create_generated_clock -name hdmi_pixel -source [get_pins {hdmi_output/serial_pll/pll/CLKOUT0}] -divide_by 5 [get_pins {hdmi_output/pixel_divider/CLKOUT}]

# Startup resets and synchronized status/mute signals cross between groups.
# Keep the serializer and pixel clocks together so timing still checks their relationship.
set_clock_groups -asynchronous -group [get_clocks {clk hdmi_reference}] -group [get_clocks {hdmi_serial hdmi_pixel}]
