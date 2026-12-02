# ACG525-V2 FPGA Demo

Firmware for the Xiaomeige ACG525-V2 evaluation board with a Gowin GW5A-LV25UG324C2/I1 FPGA.

| Output | Demo behavior |
| --- | --- |
| Seven-segment display | RTC time in `HH.MM.SS.hh` format |
| 128×64 OLED on P9 | Month banner, large date, and weekday from the PCF8563 RTC |
| HDMI on J1 | 1920×1080p60 color bars with a 1 kHz sine tone in 48 kHz, 16-bit stereo PCM |
| Gigabit Ethernet on J2 | ARP and UDP echo at `192.168.0.2:5000` |
| Optional DDR3 self-test | Two write/read passes over the full 256 MiB rank, with UART status |
| User LEDs | A four-LED sweep with button indicators |

Press **S2** to toggle HDMI mute. **S0** resets the FPGA logic and restores the tone. The OLED calendar updates as the RTC date changes.

## Build and run

1. Install Gowin EDA and Programmer. The demo was built and programmed with version 1.9.12.04. The build uses the `PLL_INIT` source supplied by the Gowin installation.
2. Follow the JTAG pin mapping and build commands from the repository root. Try the resulting `.fs` image in SRAM before programming the SPI boot flash. [Programming guide](programming.md)
3. Connect the UART USB-C port by the barrel jack to read or set the RTC. Use your board's actual COM port. [RTC setup](programming.md#set-the-rtc-from-the-pc)

Simulation covered the calendar layout and month rollover, HDMI raster, sine samples, and S2 mute. On the board, SPI boot, RTC readback, and HDMI clock and hot-plug status were verified. The OLED layout, HDMI picture and audio playback, and physical mute button still need a direct check.

The optional DDR3 build generates the Gowin controller locally. [DDR3 build and test guide](DDR3.md)

Use a gigabit link and a host on the same IPv4 subnet to try the Ethernet demo. [Ethernet setup and UART status](Ethernet.md)

## RISC-V Linux

The LiteX build provides an RV32 Linux system with a 640×480 HDMI console, Gigabit Ethernet, and USB serial. [Build and bring-up guide](linux/README.md)

## Hardware and attribution

See the board specifications for carrier interfaces, HDL pin assignments, and HDMI clocking. [EVM specifications](EVM%20specs.md)

The vendored HDMI encoder retains its upstream attribution and MIT license. [Encoder provenance](third_party/hdmi/README.md) [Encoder license](third_party/hdmi/LICENSE-MIT)
