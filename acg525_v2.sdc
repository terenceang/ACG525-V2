# The board oscillator is 50 MHz, so its period is 20 ns.
create_clock -name clk -period 20.000 [get_ports {clk}]

# PLL chain: 55 MHz reference, 742.5 MHz serializer, 148.5 MHz pixel clock.
create_generated_clock -name hdmi_reference -source [get_ports {clk}] -multiply_by 11 -divide_by 10 [get_pins {hdmi_output/reference_pll/pll/CLKOUT0}]
create_clock -name hdmi_serial -period 1.3468 [get_pins {hdmi_output/serial_pll/pll/CLKOUT0}]
create_generated_clock -name hdmi_pixel -source [get_pins {hdmi_output/serial_pll/pll/CLKOUT0}] -divide_by 5 [get_pins {hdmi_output/pixel_divider/CLKOUT}]

# Startup resets and synchronized status/mute signals cross between groups.
# Keep the serializer and pixel clocks together so timing still checks their relationship.
create_clock -name eth_rx -period 8.000 [get_ports {eth_rx_clk}]
set_clock_groups -asynchronous -group [get_clocks {clk hdmi_reference}] -group [get_clocks {hdmi_serial hdmi_pixel}] -group [get_clocks {eth_rx}]

# RXDLY centers each sampling edge in the data eye. Specify the next
# transition after either RXC edge. The opposite edge samples that data.
set_input_delay -clock eth_rx -max 3.0 [get_ports {eth_rxd[*] eth_rx_ctl}]
set_input_delay -clock eth_rx -min 1.1 [get_ports {eth_rxd[*] eth_rx_ctl}]
set_input_delay -clock eth_rx -clock_fall -max 3.0 -add_delay [get_ports {eth_rxd[*] eth_rx_ctl}]
set_input_delay -clock eth_rx -clock_fall -min 1.1 -add_delay [get_ports {eth_rxd[*] eth_rx_ctl}]

# Gowin STA treats an ODDR-generated port clock as ideal. Constrain the
# RXC-to-pin latency of all six matched TX outputs against their common
# launch clock. A -2.8 ns setup delay leaves 6.8 ns from the earlier
# falling launch edge to the pads. Compare TXD/TX_CTL to TXC at each corner.
set_output_delay -clock eth_rx -max -2.8 [get_ports {eth_txd[*] eth_tx_ctl eth_tx_clk}]
set_output_delay -clock eth_rx -min 2.8 [get_ports {eth_txd[*] eth_tx_ctl eth_tx_clk}]
