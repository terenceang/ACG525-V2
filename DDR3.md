# DDR3 on the ACG525-V2

The board has one 256 MiB x16 DDR3L chip. The V2 core schematic powers it and its FPGA I/O banks at 1.5 V. The DDR3 demo uses a 200 MHz memory clock for 400 MT/s and a 50 MHz user interface. The OLED calendar, RTC, and HDMI demo run alongside the memory test. [Board hardware](EVM%20specs.md#ddr3l-pinout-package-and-timing)

## Build the DDR3 demo

Use Gowin EDA V1.9.12.04 with `gw_sh.exe` on PATH. Download Gowin’s DDR3 Memory Interface reference design and extract the GW5A-25 project. It contains `DDR3_MC_PHY_1vs4_5a25k/project/src/pll_mDRP_intf.v`, an encrypted PLL clock-control helper used during PHY calibration. The build generates the controller locally and uses your copy of the helper. [Gowin DDR3 Memory Interface reference ZIP](https://www.gowinsemi.com/upload/database_doc/2010/document/67cebaccb9842.zip)

Run from the repository root with the path to the extracted helper.

```powershell
$bitstream = .\build.ps1 -Ddr3PllAdapter 'C:/path/to/pll_mDRP_intf.v'
```

Program the resulting bitstream in SRAM first. Running `.\build.ps1` without the adapter builds the base demo. [SRAM programming](programming.md#build-and-program-from-powershell)

## Check the memory test

The test starts at FPGA configuration and after S0 reset. It writes a pattern derived from each address to all 256 MiB, then reads the entire rank back. This write-before-read order helps catch address aliasing. It repeats the two operations with the inverted pattern so each data bit is tested in both states. The test overwrites volatile DDR3 contents, then leaves the controller idle with automatic refresh enabled.

Connect to the board UART at 115200 baud, 8N1. Send the single byte `0xA8` and read one reply byte. Use the COM port reported by Windows in place of `COM46`.

```powershell
$port = [System.IO.Ports.SerialPort]::new('COM46', 115200, 'None', 8, 'One')
$port.ReadTimeout = 1500
try {
    $port.Open()
    $port.DiscardInBuffer()
    $port.Write([byte[]]@(0xA8), 0, 1)
    '0x{0:X2}' -f $port.ReadByte()
} finally {
    $port.Dispose()
}
```

| Reply | Meaning |
| --- | --- |
| `0xE0` | Waiting for PLL and DDR3 calibration |
| `0xE1` | Calibrated, test in progress |
| `0xE3` | Both full-memory passes succeeded |
| `0xE6` | Calibration timed out |
| `0xE7` | A data mismatch, incomplete read burst, or stalled transfer ended the test |
| `0xEF` | Base firmware built without DDR3 |

The tested EVM reported `0xE1` and then `0xE3` about 18 seconds after SRAM loading. It also returned HDMI status `0xD7`. Simulation exercised command and write stalls, both pattern passes, and injected read corruption.

## How the controller connects

- The build configures Gowin’s native controller for a single rank, eight banks, 14 row bits, 10 column bits, and BL8. The controller and PHY handle DDR commands, calibration, and refresh. See `build.tcl` for the exact timing settings. [Gowin DDR3 Memory Interface User Guide](https://cdn.gowinsemi.com.cn/IPUG281E.pdf)
- A 200 MHz PLL output on CLKOUT2 drives the PHY. Its 1:4 interface delivers one 128-bit beat for each eight-word x16 burst. On a write, the test waits for command and write-data readiness together. On a read, it waits for the returned valid beat and checks the end flag.
- The controller address is packed rank, bank, row, column from most to least significant bits. The rank bit is zero and the three least significant column bits are zero for BL8 alignment. The remaining 24 bits select one of 16,777,216 bursts.
- `ddr3_demo.v` connects the clock, PHY, and board pins. `ddr3_self_test.v` is the current memory client and shows how to issue native reads and writes. The UART exposes test status. A future memory client can replace the tester in the wrapper. [Pin constraints](acg525_ddr3.cst)
