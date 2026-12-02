# ACG525-V2 EVM hardware specifications

Updated 2 December 2026. Applies to the tested Xiaomeige (小梅哥) ACG525-V2 evaluation board. Fitted components were identified from visible markings on that unit. Circuit connections are from the V2 carrier and core schematics.

## FPGA core module

| Item | Specification | Evidence |
| --- | --- | --- |
| FPGA | Gowin Arora V GW5A-LV25UG324C2/I1, UG324 package | Chip marking in board photo |
| DDR3L SDRAM | Micron D9PSK marking, associated with the MT41K128M16JT-125 family. 2 Gbit (256 MiB), organized 128M × 16, rated 1600 MT/s | Micron logo and marking in photo, marking cross-reference, 16-bit schematic wiring |
| Schematic DDR3L part | Foresee F60C1A0002-M6AR, 2 Gbit (128M × 16), rated 1866 MT/s | Core schematic, sheet 2 |
| Configuration storage | 128 Mbit (16 MiB) SPI NOR, GD25Q128ESIG specified. Gowin Programmer detected JEDEC ID `0xC84018`. | Core schematic, sheet 4, and live flash programming |
| FPGA reference clock | 50 MHz onboard oscillator | Core schematic, sheet 4 |
| Programming | FPGA JTAG via the carrier's 10-pin P5 header. The verified demo boots from SPI NOR at `0x000000`. | Core schematic, sheets 3–4, carrier sheet 1, and JTAG boot check |

### DDR3L pinout, package and timing

Both parts use the same 96-ball DDR3L x16 ball assignments and 0.8 mm pitch. The data, strobe, address, clock, control and supply balls match. Use the core schematic DDR3L pin assignments for this board.

| Device | Package body | Rated data rate |
| --- | --- | --- |
| Fitted Micron D9PSK | 8 × 14 mm | 1600 MT/s |
| Schematic Foresee F60C1A0002-M6AR | 7.5 × 13.5 mm | 1866 MT/s |

The V2 core supplies DDR3 at 1.5 V. The DDR3 demo configures a 200 MHz memory clock (400 MT/s), with a 50 MHz, 128-bit native user interface. The full 256 MiB test passed on the fitted board. [DDR3 build and verification](DDR3.md) [DDR3 pin constraints](acg525_ddr3.cst)

## Carrier peripherals

| Peripheral | Interface and hardware | Reference |
| --- | --- | --- |
| HDMI output | Type-A connector with FPGA-driven TMDS and TPD12S016 protection and sideband level translation | J1, sheet 6 |
| MIPI camera input | 24-pin FPC, four data lanes plus clock on the FPGA hard D-PHY | FPC1, sheet 8 |
| MIPI LCD output | FPC labeled LCD, with four differential data pairs, a clock pair, I²C and two control GPIOs. Routed to FPGA I/O | P3, sheet 8 |
| Parallel LCD expansion | 36-pin header with 28 FPGA signals plus power and ground | P11, sheet 7 |
| Gigabit Ethernet | RJ45 and RTL8211F-CG PHY, connected to FPGA by 2.5 V RGMII. [Demo and pinout](Ethernet.md) | J2, sheet 2 |
| FPGA USB 2.0 | USB-C connector by HDMI, wired to FPGA I/O for a soft USB core | J4, sheet 9 |
| Serial console | USB-C connector by the barrel jack, CH9102F USB-to-UART bridge and TX/RX indicators | J5, sheet 3 |
| Audio | ES8388 stereo codec with I²S audio and dedicated I²C control, blue stereo line input, green stereo line output and onboard microphone | U5, MK1, sheet 4 |
| microSD | Socket with clock, command and four data lines wired to the FPGA | J3, sheet 11 |
| Real-time clock | PCF8563T at 7-bit I²C address `0x51`, with a 32.768 kHz crystal and a fitted backup coin cell | U3, BT1, sheet 11 |
| EEPROM | 24LC64, 64 Kbit (8 KiB), on I²C | U4, sheet 11 |
| OLED | 0.96-inch-class I²C module on P9 with 3.3 V power. Factory firmware targets SSD1306-compatible 128×64 at `0x3C`. Text output works on this unit | P9, sheet 11, V2 BOM, and factory RTL |
| Seven-segment display | Eight digits in two four-digit modules, driven through two cascaded 74HC595 shift registers | U11/U12 and U13/U14, sheet 10 |
| User controls | Three pushbuttons, four user LEDs and a passive buzzer | S0–S2, D0–D3, LS1, sheets 5 and 11 |
| GPIO expansion | 40-pin DE2-compatible header with 36 FPGA signals, 3.3 V, 5 V and ground | P6, sheet 5 |
| Power | DC barrel jack, power switch and power indicator | J6, S4, D9, sheet 12 |

The parallel DVP camera header is greyed out on carrier sheet 8. Its signals are absent from the active core-to-carrier wiring. The fitted camera connector is the MIPI FPC.

## Clock, Display, and User LED Pins

The clock demo uses the following UG324 ball assignments from the V2 carrier and core schematics. The [Gowin pin constraints](acg525_v2.cst) use the V2 bank voltages. The vendor Chapter 13 example uses the same display pin locations with older voltage settings.

| RTL port | Board signal | FPGA ball | I/O standard |
| --- | --- | --- | --- |
| `clk` | `CLK_G`, 50 MHz oscillator | T9 | LVCMOS33 |
| `reset_n` | `KEY0` (S0), active low | B16 | LVCMOS15 |
| `key1_n` | `KEY1` (S1), active low | A15 | LVCMOS15 |
| `key2_n` | `KEY2` (S2), active low | C15 | LVCMOS15 |
| `ds` | `FPGA_SEG_DIO`, serial data | F4 | LVCMOS25 |
| `sh_cp` | `FPGA_SEG_SCLK`, shift clock | H4 | LVCMOS25 |
| `st_cp` | `FPGA_SEG_RCLK`, output latch clock | F3 | LVCMOS25 |
| `user_led[0]` | `LED0` (D0), active high | D14 | LVCMOS15 |
| `user_led[1]` | `LED1` (D1), active high | C14 | LVCMOS15 |
| `user_led[2]` | `LED2` (D2), active high | B9 | LVCMOS15 |
| `user_led[3]` | `LED3` (D3), active high | A9 | LVCMOS15 |
| `oled_scl` | P9 I²C clock, shared with RTC and EEPROM | R3 | LVCMOS33, open drain |
| `oled_sda` | P9 I²C data, shared with RTC and EEPROM | T3 | LVCMOS33, open drain |
| `uart_rx` | `UART_RXD`, CH9102 TX to FPGA | U8 | LVCMOS33 |
| `uart_tx` | `UART_TXD`, FPGA TX to CH9102 RX | V8 | LVCMOS33 |

The display signals pass through U7, which translates the FPGA's 2.5 V bank signals to the 3.3 V shift registers. Each 16-bit frame shifts out most significant bit first. Bits 15 through 8 carry the active-low decimal point and segments in the order `DP, g, f, e, d, c, b, a`. Bits 7 through 0 carry the active-high one-hot digit select. A rising edge on `st_cp` transfers the complete frame to the outputs.

See [Programming the ACG525-V2](programming.md#clock-oled-and-led-demo) for the demo behavior and build commands.

## HDMI Output

J1 is a Type-A HDMI output. The FPGA drives the four TMDS pairs, and the carrier's TPD12S016 provides ESD protection and sideband level translation. The pin assignments below match the build constraints. [Gowin pin constraints](acg525_v2.cst)

| RTL port | Function | UG324 ball (P, N for pairs) | I/O standard |
| --- | --- | --- | --- |
| `hdmi_clk_p`, `hdmi_clk_n` | TMDS clock | M10, N9 | LVDS25 |
| `hdmi_data_p[0]`, `hdmi_data_n[0]` | TMDS data lane 0 | R7, T7 | LVDS25 |
| `hdmi_data_p[1]`, `hdmi_data_n[1]` | TMDS data lane 1 | T6, V6 | LVDS25 |
| `hdmi_data_p[2]`, `hdmi_data_n[2]` | TMDS data lane 2 | R5, T5 | LVDS25 |
| `hdmi_hpd` | Hot-plug detect input | N8 | LVCMOS33 |

The flashed demo uses a fixed **1920×1080 progressive mode at 60 Hz** (VIC 16) with eight vertical color bars. The FPGA derives a 148.5 MHz pixel clock and a 742.5 MHz DDR serializer clock from the board's 50 MHz oscillator. Each TMDS data lane runs at 1.485 Gb/s.

HDMI carries a continuous 1 kHz sine-wave tone in 16-bit stereo PCM at 48 kHz. Press **S2** once to mute both channels and again to restore the tone. The video stays active and the audio stream continues with zero-valued samples while muted. **S0** resets the demo to unmuted. [Demo controls and programming](programming.md#clock-oled-and-led-demo)

The demo booted from verified SPI flash. After reboot, UART diagnostics reported `0xD7`, confirming PLL lock, pixel clock startup, and HDMI hot-plug detection. The displayed picture, audible tone, and physical mute button remain unverified on the board.

## OLED Identification

- **Connector.** V2 carrier sheet 11 shows P9 pin 1 as GND, pin 2 as 3.3 V, pin 3 as SCL, and pin 4 as SDA. The clock and data lines are shared with the RTC and EEPROM.
- **Size.** The V2 carrier BOM (`ACG525-CB-V2-260316.xlsx`, sheet `ACG525-CB`, row 73) lists P9 as a socket with footprint `LCD4-0r96-27r3x27r8MM`. The editable schematic uses the same footprint, indicating a 0.96-inch-class module with a nominal 27.3 × 27.8 mm footprint. The BOM lists the socket and footprint but gives no panel part number.
- **Address and geometry.** In `08_厂家固件/ACG525_Factory_Firmware_RTL.rar`, `src/i2c/oled_init.v` selects write byte `0x78` (7-bit address `0x3C`). Its `oled_init_table.v` configures a 64-row multiplex ratio with `A8 3F` and sends 128 bytes to each of eight pages starting at column zero. It also sends `20 02` for page mode and `8D 14` to enable the SSD1306 charge pump. This identifies the factory target as **SSD1306-compatible 128×64**. The exact fitted controller remains unconfirmed. [SSD1306 datasheet and charge-pump note](https://cdn-shop.adafruit.com/datasheets/SSD1306.pdf)
- **Color.** The factory bitmap contains one bit per pixel, and the hardware references give no emission color. A yellow/blue variant can use the same interface and bitmap, with the upper 16 rows yellow and the lower 48 blue. A lit panel or module marking is needed to identify the fitted variant. [Example two-zone module](https://www.waveshare.com/wiki/0.96inch_OLED_%28A%29)

The OLED demo draws a calendar card from the PCF8563. It shows the month in a banner, a large day-of-month number, and the weekday below. The card refreshes when the RTC date changes and shows “SET RTC” until it receives a valid date. Simulation confirmed the layout and month rollover. The board returned a valid calendar after SPI boot. The physical OLED layout still needs a visual check. [Demo and RTC setup](programming.md#clock-oled-and-led-demo)

## Audio and Buzzer

The HDMI demo sends its own digital PCM over J1. The HDMI audio path and the ES8388 analog audio path are independent.

The ES8388 combines stereo ADC and DAC paths with microphone gain, mixers, and a headphone amplifier. It supports up to 24-bit audio at 8–96 kHz. The blue jack feeds the codec's `LIN1` and `RIN1` inputs. The onboard `MK1` microphone circuit reaches the second input pair.

Treat the green jack as a **line output**. U5's amplified `LOUT1` and `ROUT1` channels each pass through a 47 µF coupling capacitor and a 470 Ω series resistor before the jack. The resistors substantially attenuate the signal into low-impedance headphones. Use powered speakers or an external amplifier for a passive speaker.

The dedicated codec control bus has pull-ups to the 2.5 V `VCCIO67` rail. The board pulls `CE` low, giving an expected 7-bit I²C address of `0x10` (`0x20` write and `0x21` read on the wire). The audio stream uses I²S. A 48 kHz stereo stream with two 32-bit slots per frame uses 48 kHz `LRCK`, 3.072 MHz `BCLK`, and 12.288 MHz `MCLK` at 256× the sample rate. The ES8388 supports master and slave modes.

| Board net | FPGA ball | Role |
| --- | --- | --- |
| `AUD_I2C_SCL` | L7 | Codec control clock |
| `AUD_I2C_SDA` | H5 | Codec control data |
| `I2S_MCLK` | J6 | Codec master clock input |
| `I2S_BCLK` | K5 | Serial bit clock |
| `I2S_DACLRC` | K6 | Codec's `LRCK` frame clock |
| `I2S_DACDAT` | E3 | FPGA samples to the DAC |
| `I2S_ADCDAT` | H3 | ADC samples to the FPGA |
| `I2S_ADCLRC` | J7 | Carrier net label. U5's single `LRCK` pin is wired to `I2S_DACLRC` |
| `BEEP` | A16 | Transistor driver for passive buzzer `LS1` |

A square wave on `BEEP` makes tones. This buzzer circuit is independent of the codec. The schematics show a buzzer and audio jacks, with no separate built-in speaker.

## Sources

- Manufacturer’s carrier and core schematics, `ACG525-CB_V2.pdf` and `ACG525-CORE-V2.pdf`.
- [Micron D9PSK marking cross-reference](https://file.jotrin.com/product/parts/MT41K128M16JT_125_IT-K). The short top marking supports the memory family and organization. The full ordering suffix is unconfirmed.
- Micron 2Gb DDR3L SDRAM datasheet, Rev. P, figures 7 and 9 (x16 ball map and JT package drawing).
- Foresee F60C1A0002-M6 datasheet, Rev. 1.5, figures 3 and 17 (x16 ball map and package drawing).
- [Everest Semiconductor ES8388 datasheet](https://www.pawpaw.cn/media/documents/2021-12/ES8388_DS.pdf), clocking, pin descriptions, and control interface. Board connections are from the V2 carrier sheets 1, 4, and 11 and core sheet 4.
