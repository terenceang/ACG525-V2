# HDMI packet encoder

This directory contains the HDMI packet and TMDS symbol encoder from [thisiseth/tang-primer-25k-spi-io at commit `cce99075`](https://github.com/thisiseth/tang-primer-25k-spi-io/tree/cce99075f06d0946c8a70c221118df2c4b57fe2a/src/fpga/spi_io_bridge/src/hdmi). It is derived from [Sameer Puri's hdl-util/hdmi](https://github.com/hdl-util/hdmi). See [LICENSE-MIT](LICENSE-MIT).

## ACG525-V2 integration

The encoder exports parallel TMDS symbols to the board-specific serializer. The board uses HDMI VIC 16 for 1920×1080p60 with a 148.5 MHz pixel clock. Clocking and serialization are in [hdmi_demo.sv](../../hdmi_demo.sv). The packet picker uses a fixed multiplexer over its five implemented packet types and emits an all-zero null packet by default. Audio arrives as 16-bit stereo PCM at 48 kHz on a pixel-domain sample enable. The fixed clock ratio gives `N = 6144` and `CTS = 148500` in the Audio Clock Regeneration packets. The board's pattern generator supplies the 1 kHz sine wave. Muting feeds zero-valued samples to the encoder at the same cadence. [Pattern generator](../../hdmi_pattern.v) [Board programming guide](../../programming.md#clock-oled-and-led-demo)
