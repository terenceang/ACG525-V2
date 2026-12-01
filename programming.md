# Programming the ACG525-V2 EVM

This guide covers the **Gowin USB Cable (FYDK High Speed Cable)**, a rainbow breakout harness, and the **ACG525-V2** carrier with a **GW5A-LV25UG324C2/I1** core module. The wiring was checked against the programmer label, Gowin UG112 and the V2 schematics. JTAG scan, SRAM programming, and SPI flash programming and verification succeeded with Gowin V1.9.12.04.

## JTAG cable wiring

P5 is the shrouded 2×5, 2.54 mm header along the top edge, between the two USB-C ports. **Plug the keyed IDC connector into EVM P5 and connect the individual loose leads to the Gowin programmer using the signal mapping below.** A straight-through 10-pin cable between the two devices misroutes TDI, TDO, TMS and VREF.

| EVM P5 pin | Signal | Expected lead color* | Gowin programmer pin | FPGA ball or board net |
| ---: | --- | --- | ---: | --- |
| 1 | TCK | Brown | 1 | A17 |
| 2 | GND | Red | 2 | GND |
| 3 | TDO | Orange | 5 | D16 |
| 4 | VREF | Yellow | 6 | VCC3P3 |
| 5 | TMS | Green | 9 | B18 |
| 9 | TDI | White | 3 | D15 |
| 10 | GND | Black | 10 | GND |

\* Example for a harness with brown on IDC contact 1 and the conductors in standard sequential IDC order. Verify each connection with continuity before using the colors. With this mapping, red is ground and yellow is the 3.3 V reference.

Gowin pins 4, 7 and 8 and EVM P5 pins 6, 7 and 8 are unconnected. Leave these positions open. The 3.3 V rail on P5 pin 4 supplies the programmer's target-side reference. The same rail powers the FPGA's JTAG bank (bank 10). The EVM takes power from its normal board supply. Keep USB 5 V and barrel-jack power off the VREF connection.

### Numbering and rainbow lead verification

| End of header | Odd column | Even column |
| --- | --- | --- |
| Pin-1 end | 1 | 2 |
| Second pair | 3 | 4 |
| Middle pair | 5 | 6 |
| Fourth pair | 7 | 8 |
| Opposite end | 9 | 10 |

Use each header's physical pin-1 marking and keyed housing to orient the grid. Viewing the loose IDC plug from its opposite side mirrors the layout. Use the programmer's printed signal diagram to locate the contacts for the individual leads.

1. With the harness unplugged at both ends, check continuity from each required IDC contact (1, 2, 3, 4, 5, 9 and 10) to its loose lead. Use the measured mapping if it differs from the expected colors.
2. With the EVM off and the programmer USB unplugged, seat the keyed IDC plug in P5. Connect the verified ground and four signal leads to the programmer. Leave the VREF lead free for the voltage check. Keep unused ends insulated.
3. Power the EVM from its normal supply. Measure about **3.3 V** from the verified P5 pin 4 lead to P5 pin 2 or 10 ground. Switch the EVM off, connect the verified P5 pin 4 lead to programmer pin 6, and recheck the wiring.
4. Connect the programmer to the PC by USB and power the EVM. Keep the breakout leads short and secure.

## First scan and volatile programming

1. Open **Gowin Programmer**. In **Edit → Setting → Cable Setting**, select the detected Gowin USB cable and port. Start at **2 MHz** if available, or the lowest available clock if the scan is unstable. The driver or cable-type label can differ by programmer revision.
2. Run **Scan** to detect the JTAG chain. Expect a single GW5A-family device on this board. Check the detected device against the fitted FPGA before programming.
3. Open the detected row's **Device Configuration** and choose **SRAM Mode → SRAM Program**. Select a Gowin-generated `.fs` bitstream built for the ACG525-V2 and its fitted FPGA. Save the settings and run **Program/Configure**.
4. Check the Programmer output, then check the seven-segment clock, LED sweep, and OLED calendar. With an HDMI display connected, check the color bars and use S2 to mute and restore the tone. A power cycle reloads the SPI boot image.

## Clock, OLED, and LED Demo

| Source | Role |
| --- | --- |
| [`top.v`](top.v) | Board top module, shared I²C wiring, S2 mute control, and seven-segment test pattern selection |
| [`seven_segment.v`](seven_segment.v) | Hex decoder, digit scan, and 74HC595 serial driver |
| [`led_sweep.v`](led_sweep.v) | Four-LED sweep with direction reversal at each end |
| [`buttons.v`](buttons.v) | Button inputs, with clock synchronization for S1 and S2 |
| [`oled_display.v`](oled_display.v) | Open-drain I²C calendar card for the OLED on P9 |
| [`rtc_clock.v`](rtc_clock.v), [`rtc_pcf8563.v`](rtc_pcf8563.v), [`rtc_uart.v`](rtc_uart.v) | RTC clock display, PCF8563 calendar transfers, and PC serial link |
| [`hdmi_demo.sv`](hdmi_demo.sv), [`hdmi_pattern.v`](hdmi_pattern.v) | HDMI clocking, eight color bars, and a 1 kHz stereo sine wave |
| [HDMI packet encoder](third_party/hdmi/README.md) | TMDS symbol encoding and audio packet generation |
| [`acg525_v2.cst`](acg525_v2.cst) and [`acg525_v2.sdc`](acg525_v2.sdc) | V2 pin assignments and clock constraints |

- The seven-segment display shows RTC wall time as `HH.MM.SS.hh`, where `hh` is estimated from the 50 MHz clock between RTC second changes. S0 resets the FPGA logic, and the RTC retains its calendar while its backup battery is good.
- The seven-segment display refreshes one digit per millisecond, for 125 complete scans per second. The driver captures the time at the start of each scan so all eight digits use the same timestamp.
- An empty `DISPLAY_TEXT` selects the clock. Set it to `"8.8.8.8.8.8.8.8."` to test every segment and decimal point. The `display_7seg()` function accepts up to eight hex digits with optional periods. Each period lights the point on the preceding digit. Shorter values are padded with leading zeros.
- The red user LEDs step `D0 → D1 → D2 → D3 → D2 → D1 → D0` every 125 ms and repeat.
- Hold S0 to reset the FPGA and light D0. Hold S1 for D1, S2 for D2, or S1 and S2 together for both. Releasing the buttons restores the LED sweep. S0 leaves the RTC calendar intact.
- Connect the HDMI output to a TV or monitor with HDMI audio. The fixed HDMI mode is 1920×1080p60 (VIC 16) with eight vertical color bars. The audio stream is 16-bit stereo PCM at 48 kHz, with the same 1 kHz sine wave on both channels. Press S2 once to mute and again to restore the tone. S2 uses a 10 ms debounce and toggles once per press. HDMI keeps sending video and silent audio while muted. S0 restores the tone.
- The HDMI build uses Gowin's `PLL_INIT` helper from the local IDE installation for both PLL stages. The first PLL generates a 55 MHz reference from the 50 MHz board oscillator. The second generates the 742.5 MHz serializer clock, which is divided by five for the 148.5 MHz pixel clock. [Gowin PLLA initialization guide](https://cdn.gowinsemi.com.cn/UG306E.pdf#page=106)
- The OLED shows the month in an inverted banner, the day of the month in large digits, and the weekday below. It refreshes when the RTC date changes, including after a date correction over UART. While waiting for a valid RTC calendar, it shows dashes and “SET RTC.” The driver uses 128×64 page addressing, tries address `0x3C` before `0x3D`, and waits for RTC transfers to finish before refreshing. A busy I²C bus at startup triggers a nine-clock recovery and STOP before initialization. [OLED identification notes](EVM%20specs.md#oled-identification)

Simulation checked the seven-segment scan and LED sequence, the OLED layout and month rollover, and the HDMI raster, sine samples, and mute behavior. The board reloaded the verified SPI image, returned a valid RTC calendar, and reported HDMI status `0xD7`. The OLED layout, HDMI picture and sound, and physical mute button still need a direct check on the board.

### Set the RTC from the PC

Use the UART USB-C connector by the barrel jack. Find the CH9102 entry with `pnputil /enum-devices /connected /class Ports`. The board enumerated as `COM46` on the tested PC. Close any serial monitor using the port first.

```powershell
.\sync_rtc.ps1 -Port COM46
.\sync_rtc.ps1 -Port COM46 -ReadOnly
```

The first command writes the PC's local date, weekday, and time to the PCF8563 and verifies the returned calendar. The read-only command checks the running clock and calendar. Both commands passed on the board over `COM46`, with the live RTC readback matching PC time to the second. Repeat the sync after a time-zone change or if the backup battery is replaced. When the RTC reports voltage low, the FPGA waits for a valid calendar. Use the first command to set the clock if the OLED shows “SET RTC.”

The serial link runs at 115200 baud, 8N1. A set request starts with `0xA5`, followed by seven calendar bytes in RTC register order starting at register `0x02`, then their XOR checksum. A read request is `0xA6`. The FPGA replies with `0x5A` followed by the seven RTC readback bytes, or `0x15` on error. The RTC supplies whole seconds, and the FPGA polls about every 10 ms and uses its own clock to estimate hundredths.

Send `0xA7` on the same serial port for HDMI diagnostics. The reply is `0xD0` plus flags for PLL lock (bit 2), pixel clock startup (bit 1), and monitor hot plug (bit 0). `0xD7` means all three flags are set.

### Build and Program from PowerShell

Run from the repository root with Gowin's `gw_sh.exe` and `programmer_cli.exe` on `PATH`. This builds in a temporary directory. The Tcl target uses device version A, which Gowin displays as `GW5A-25A`. The CPU and slave-SPI GPIO options free the shared R3 and T3 pins for OLED I²C.

```powershell
$repo = (Get-Location).Path.Replace('\', '/')
$gowinIde = Split-Path (Split-Path (Get-Command gw_sh.exe).Source -Parent) -Parent
$pllInit = (Join-Path $gowinIde 'ipcore\PLL_ADV\data\PLLA\pll_init.v').Replace('\', '/')
if (-not (Test-Path -LiteralPath $pllInit)) { throw 'Gowin PLL initialization source is missing' }
$build = Join-Path ([System.IO.Path]::GetTempPath()) ("acg525-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $build | Out-Null
@"
if {[catch {
    set_device -name GW5A-25 -device_version A GW5A-LV25UG324C2/I1
    add_file {$repo/top.v}
    add_file {$repo/seven_segment.v}
    add_file {$repo/led_sweep.v}
    add_file {$repo/buttons.v}
    add_file {$repo/oled_display.v}
    add_file {$repo/rtc_clock.v}
    add_file {$repo/rtc_pcf8563.v}
    add_file {$repo/rtc_uart.v}
    add_file {$repo/hdmi_pattern.v}
    add_file {$repo/hdmi_demo.sv}
    add_file {$pllInit}
    foreach source [glob {$repo/third_party/hdmi/*.sv}] {
        add_file [set source]
    }
    add_file {$repo/acg525_v2.cst}
    add_file {$repo/acg525_v2.sdc}
    set_option -top_module top -output_base_name acg525_clock -verilog_std sysv2017
    set_option -use_cpu_as_gpio 1 -use_sspi_as_gpio 1
    run all
} err]} { puts stderr [set err]; exit 1 }
exit
"@ | Set-Content -LiteralPath (Join-Path $build 'build.tcl') -Encoding ASCII
Push-Location $build
try {
    gw_sh.exe build.tcl
    if ($LASTEXITCODE -ne 0) { throw "Gowin build failed" }
} finally {
    Pop-Location
}
$bitstream = Join-Path $build 'impl\pnr\acg525_clock.fs'
```

List USB endpoints, then scan using the JTAG endpoint. On the tested PC, location `561` was channel 0 and `562` was channel 1. Use the location reported on your PC. The scan at 2 MHz returned one device with ID `0x0001281B`. Gowin reports several GW5A-family names for this shared ID, so use the fitted part and build target to select `GW5A-25A`.

```powershell
programmer_cli.exe --scan-cables
$cable = 'Gowin USB Cable(FT2CH)'
$location = 561
programmer_cli.exe --scan --cable $cable --location $location --frequency 2MHz
```

Once the scan matches, use operation `2` for **SRAM Program**. Check for `Finished.`, then use operation `73` to read the user code and compare it to the `//UserCode:` header in the bitstream. The tested Programmer version switched the JTAG rate to 15 MHz during SRAM programming.

```powershell
$targetArgs = @('--device', 'GW5A-25A', '--chain_index', '0', '--chain_size', '1',
                '--cable', $cable, '--location', $location, '--frequency', '2MHz')
programmer_cli.exe @targetArgs --operation_index 2 --fsFile $bitstream
programmer_cli.exe @targetArgs --operation_index 73
Get-Content -LiteralPath $bitstream -TotalCount 20 | Select-String '//UserCode:'
```

## Persistent boot image

The core schematic lists a **GD25Q128ESIG 128 Mbit SPI NOR** as the configuration flash. After the same bitstream works in SRAM, choose **External Flash Mode Arora V** (shown as **External Flash Mode 5A** in some versions) if you intend to replace the boot image. Select the board bitstream, use the boot address `0x000000` for a normal single-image configuration, and choose the applicable erase/program/verify option. The equivalent CLI sequence uses operation `54` to erase, program, and verify the external SPI image. Run the first command and wait for “Program and Verify Flash successfully.” Operation `1` reloads the image from flash. The user code from operation `73` should match the bitstream header.

```powershell
programmer_cli.exe @targetArgs --operation_index 54 --spiaddr 0x000000 --fsFile $bitstream
programmer_cli.exe @targetArgs --operation_index 1
programmer_cli.exe @targetArgs --operation_index 73
Get-Content -LiteralPath $bitstream -TotalCount 20 | Select-String '//UserCode:'
```

After boot, use the read-only RTC command to check that the board returns a valid calendar. Send `0xA7` to verify HDMI status if a monitor is connected.

The vendor reference package names its factory recovery image `ACG525_Factory_Firmware_usb.fs`. Obtain the recovery image that matches your board revision from the vendor. Preserve a separate flash dump if you need an exact backup of your current image before erasing.

## If the scan fails

| Symptom | First checks |
| --- | --- |
| Programmer is absent from Cable Setting | Check USB connection, Windows device enumeration and the driver for the detected cable type. |
| Cable appears but no FPGA is detected | Check EVM power, common ground and 3.3 V at VREF. Recheck pin 1 and the four signal connections, especially programmer 3 → P5 9, 5 → P5 3 and 9 → P5 5. |
| FPGA appears intermittently | Shorten the leads, use both ground returns if available, and lower the JTAG clock. |

## References

- Vendor carrier schematic, `ACG525-CB_V2.pdf`, sheet 1 for P5 and sheet 12 for board power.
- Vendor core schematic, `ACG525-CORE-V2.pdf`, sheet 3 for FPGA JTAG balls and bank supply, and sheet 4 for the configuration flash.
- [Gowin USB Programming Download Cable User Guide, UG112, section 2.4](https://www.gowinsemi.com/upload/database_doc/206/document/68b8a03ea0c3f.pdf).
- [Gowin Programmer User Guide, SUG502, chapter 3](https://cdn.gowinsemi.com.cn/SUG502E.pdf).
- Programmer pinout label for the Gowin USB Cable (FYDK High Speed Cable).
