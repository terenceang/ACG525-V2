#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause
"""Single-hart RV32 Linux SoC for the ACG525-CORE-V2 and ACG525-CB-V2."""

import argparse
from pathlib import Path

from migen import ClockDomain, If, Instance, Replicate, Signal
from migen.fhdl.simplify import SplitMemory
from migen.fhdl.structure import _Fragment
from migen.genlib.cdc import MultiReg
from migen.genlib.resetsync import AsyncResetSynchronizer

from litex.build.generic_platform import IOStandard, Misc, Pins, Subsignal
from litex.build.gowin.platform import GowinPlatform
from litex.gen import LiteXModule
from litex.soc.interconnect.stream import Endpoint
from litex.soc.interconnect.csr import CSRStorage
from litex.soc.cores.clock.gowin_gw5a import GW5APLL
from litex.soc.cores.cpu.vexriscv_smp.core import VexRiscvSMP
from litex.soc.cores.video import VideoFrameBuffer, VideoGowinHDMIPHY, video_timing_layout
from litex.soc.integration.builder import Builder
from litex.soc.integration.soc_core import SoCCore

from litedram.core.controller import ControllerSettings
from litedram.modules import DDR3Module, _SpeedgradeTimings, _TechnologyTimings
from litedram.phy import GW5DDRPHY


REF_HZ = 50_000_000
SYS_HZ = 50_000_000
HDMI_PIXEL_HZ = 25_000_000

def ddr_pin(name, pins, *, standard="SSTL15_I", drive=12):
    return Subsignal(name, Pins(pins), IOStandard(standard),
        Misc(f"PULL_MODE=NONE DRIVE={drive} BANK_VCCIO=1.5"))


# Core V2 schematic pp. 2, 3 and 4. Carrier V2 schematic pp. 1 and 3.
IO = [
    ("clk50", 0, Pins("T9"), IOStandard("LVCMOS33")),
    ("serial", 0, Subsignal("tx", Pins("V8")), Subsignal("rx", Pins("U8")),
        IOStandard("LVCMOS33")),
    ("ddram", 0,
        ddr_pin("a", "A3 A6 B3 C7 B4 C8 C4 C6 D4 A2 E6 B6 A5 B2"),
        ddr_pin("ba", "D6 A4 D8"),
        ddr_pin("ras_n", "G8"),
        ddr_pin("cas_n", "F8"),
        ddr_pin("we_n", "E8"),
        ddr_pin("cs_n", "E7"),
        ddr_pin("dm", "F9 F13"),
        ddr_pin("dq", "A12 B11 G9 G11 A11 C10 F10 A10 C13 A13 E11 F11 C12 D12 B14 A14"),
        ddr_pin("dqs_p", "D11 F12", standard="SSTL15D_I", drive=8),
        ddr_pin("dqs_n", "C11 E12", standard="SSTL15D_I", drive=8),
        ddr_pin("clk_p", "D9", standard="SSTL15D_I", drive=8),
        ddr_pin("clk_n", "C9", standard="SSTL15D_I", drive=8),
        ddr_pin("cke", "C5", drive=8),
        ddr_pin("odt", "F7"),
        ddr_pin("reset_n", "A7"),
    ),
]


# Carrier V2 HDMI sheet and P8 connector. Bank 5 is powered at 3.3 V.
HDMI_IO = [
    ("hdmi", 0,
        Subsignal("clk_p", Pins("M10")), Subsignal("clk_n", Pins("N9")),
        Subsignal("data0_p", Pins("R7")), Subsignal("data0_n", Pins("T7")),
        Subsignal("data1_p", Pins("T6")), Subsignal("data1_n", Pins("V6")),
        Subsignal("data2_p", Pins("R5")), Subsignal("data2_n", Pins("T5")),
        IOStandard("LVCMOS33D"), Misc("PULL_MODE=NONE DRIVE=8 BANK_VCCIO=3.3"),
    ),
]


# The RTL8211F and FPGA bank 7 share the 2.5 V VCCIO67 rail.
ETH_IO = [
    ("eth_clocks", 0,
        Subsignal("rx", Pins("L5")),
        Subsignal("tx", Pins("C1")),
        IOStandard("LVCMOS25")),
    ("eth", 0,
        Subsignal("rx_data", Pins("G3 G1 F6 F5")),
        Subsignal("rx_ctl", Pins("E1")),
        Subsignal("tx_data", Pins("D2 D1 F2 F1")),
        Subsignal("tx_ctl", Pins("C2")),
        Subsignal("reset_n", Pins("G6")),
        Subsignal("mdc", Pins("D3")),
        Subsignal("mdio", Pins("E4")),
        IOStandard("LVCMOS25")),
]


class FixedVideoTiming(LiteXModule):
    """640x480 raster with only the enable CSR needed by the LiteX BIOS."""

    def __init__(self):
        self._enable = CSRStorage(reset=1)
        self.source = source = Endpoint(video_timing_layout)
        enabled = Signal()
        x = Signal(max=800)
        y = Signal(max=525)
        self.specials += MultiReg(self._enable.storage, enabled, "hdmi")
        self.sync.hdmi += If(~enabled,
            x.eq(0),
            y.eq(0),
        ).Elif(source.ready,
            If(x == 799,
                x.eq(0),
                If(y == 524, y.eq(0)).Else(y.eq(y + 1)),
            ).Else(x.eq(x + 1)),
        )
        self.comb += [
            source.valid.eq(enabled),
            source.first.eq((x == 0) & (y == 0)),
            source.last.eq((x == 799) & (y == 524)),
            source.hcount.eq(x),
            source.vcount.eq(y),
            source.hres.eq(640),
            source.vres.eq(480),
            source.de.eq((x < 640) & (y < 480)),
            source.hsync.eq((x >= 656) & (x < 752)),
            source.vsync.eq((y >= 490) & (y < 492)),
        ]


class HDMIColorBars(LiteXModule):
    """Generate fixed 640x480 timings and eight 80-pixel bars in the pixel domain."""

    def __init__(self, sink):
        x = Signal(max=800)
        y = Signal(max=525)
        bar_pixel = Signal(max=80)
        bar = Signal(3)

        self.sync.hdmi += If(x == 799,
            x.eq(0),
            y.eq(y + 1),
            If(y == 524, y.eq(0)),
            bar_pixel.eq(0),
            bar.eq(0),
        ).Else(
            x.eq(x + 1),
            If(bar_pixel == 79,
                bar_pixel.eq(0),
                bar.eq(bar + 1),
            ).Else(bar_pixel.eq(bar_pixel + 1)),
        )
        self.comb += [
            sink.valid.eq(1),
            sink.de.eq((x < 640) & (y < 480)),
            sink.hsync.eq(~((x >= 656) & (x < 752))),
            sink.vsync.eq(~((y >= 490) & (y < 492))),
            sink.r.eq(Replicate(~bar[1], 8)),
            sink.g.eq(Replicate(~bar[2], 8)),
            sink.b.eq(Replicate(~bar[0], 8)),
        ]


class F60C1A0002(DDR3Module):
    # FORESEE Rev 1.5, section 3.20. Use conservative activate timings
    # and the 3.9 us high-temperature refresh interval.
    nbanks = 8
    nrows = 16384
    ncols = 1024
    technology_timings = _TechnologyTimings(
        tREFI=3900, tWTR=(4, 7.5), tCCD=(4, None), tRRD=(6, 10), tZQCS=(64, 80))
    speedgrade_timings = {"default": _SpeedgradeTimings(
        tRP=13.125, tRCD=13.125, tWR=15, tRFC=(160, None), tFAW=(None, 45), tRAS=36)}


class ClockReset(LiteXModule):
    # Clock/reset sequence follows LiteX-Boards' Tang Mega 138K GW5 DDR3
    # target (BSD-2-Clause), with the GW5A-25A PLLA and this board's clocks.
    def __init__(self, platform, with_hdmi=False):
        self.rst = Signal()
        self.phy_stop = Signal()
        self.phy_reset = Signal()
        self.cd_sys = ClockDomain("sys")
        self.cd_por = ClockDomain("por", reset_less=True)
        self.cd_init = ClockDomain("init")
        self.cd_sys2x = ClockDomain("sys2x", reset_less=True)
        self.cd_sys2x_i = ClockDomain("sys2x_i", reset_less=True)

        ref = platform.request("clk50")
        platform.add_period_constraint(ref, 1e9 / REF_HZ)

        por_count = Signal(16, reset=0xffff)
        reset_toggle = Signal(reset_less=True)
        reset_por = Signal()
        reset_por_previous = Signal()
        self.sync.sys += If(self.rst, reset_toggle.eq(~reset_toggle))
        self.specials += MultiReg(reset_toggle, reset_por, "por")
        self.sync.por += [
            reset_por_previous.eq(reset_por),
            If(reset_por != reset_por_previous,
                por_count.eq(0xffff)
            ).Elif(por_count != 0,
                por_count.eq(por_count - 1)
            ),
        ]

        self.pll = pll = GW5APLL(devicename=platform.devicename, device=platform.device, name="ddr_pll")
        pll.register_clkin(ref, REF_HZ)
        pll.create_clkout(self.cd_sys2x_i, 2 * SYS_HZ, with_reset=False)
        # Gowin derives the PLLA and CLKDIV clocks from this reference clock.
        self.comb += [
            self.cd_por.clk.eq(ref),
            self.cd_init.clk.eq(ref),
            pll.reset.eq(por_count != 0),
        ]
        self.specials += [
            AsyncResetSynchronizer(self.cd_init, pll.reset),
            Instance("DHCE",
                i_CLKIN=self.cd_sys2x_i.clk, i_CEN=self.phy_stop, o_CLKOUT=self.cd_sys2x.clk),
            Instance("CLKDIV",
                p_DIV_MODE="2", i_CALIB=0, i_HCLKIN=self.cd_sys2x.clk,
                i_RESETN=~self.phy_reset, o_CLKOUT=self.cd_sys.clk),
            AsyncResetSynchronizer(self.cd_sys, ~pll.locked | self.phy_reset),
        ]
        if with_hdmi:
            self.cd_hdmi = ClockDomain("hdmi")
            self.cd_hdmi5x = ClockDomain("hdmi5x", reset_less=True)
            pll.create_clkout(self.cd_hdmi5x, 5 * HDMI_PIXEL_HZ, margin=1e-6, with_reset=False)
            self.specials += [
                Instance("CLKDIV", name="hdmi_clkdiv",
                    p_DIV_MODE="5", i_CALIB=0, i_HCLKIN=self.cd_hdmi5x.clk,
                    i_RESETN=pll.locked, o_CLKOUT=self.cd_hdmi.clk),
                AsyncResetSynchronizer(self.cd_hdmi, ~pll.locked),
            ]


class ACG525V2Platform(GowinPlatform):
    bios_rom = None

    def get_verilog(self, fragment, **kwargs):
        if self.bios_rom is not None:
            # Split after Builder initializes the ROM, so both banks carry
            # the compiled BIOS contents when the Verilog is generated.
            rom_specials = {self.bios_rom, *self.bios_rom.ports}
            rom_fragment = _Fragment(specials=rom_specials)
            SplitMemory().transform_fragment(None, rom_fragment)
            fragment.specials.difference_update(rom_specials)
            fragment += rom_fragment
        return super().get_verilog(fragment, **kwargs)


class ACG525V2SoC(SoCCore):
    def __init__(self, with_hdmi=False, with_hdmi_console=False, with_ethernet=False):
        with_hdmi = with_hdmi or with_hdmi_console
        platform = ACG525V2Platform("GW5A-LV25UG324C2/I1", IO, devicename="GW5A-25A")
        if with_hdmi:
            platform.add_extension(HDMI_IO)
            # HDMI data pair 2 shares the CPU and slave-SPI configuration pins.
            platform.toolchain.options["use_cpu_as_gpio"] = 1
            platform.toolchain.options["use_sspi_as_gpio"] = 1
        if with_ethernet:
            platform.add_extension(ETH_IO)
        self.crg = ClockReset(platform, with_hdmi=with_hdmi)
        # One Wishbone memory path avoids the wide BRAM FIFOs used by the
        # processor's two native DDR ports in the full-peripheral build.
        VexRiscvSMP.wishbone_memory = with_hdmi_console and with_ethernet
        SoCCore.__init__(self, platform, SYS_HZ, ident="ACG525-v2 RISC-V Linux",
            cpu_type="vexriscv_smp", cpu_variant="linux", uart_baudrate=115200,
            integrated_rom_size=24 * 1024 if with_hdmi_console else 0x10000,
            integrated_sram_size=0x2000)
        if with_hdmi_console:
            # Pack the BIOS into a 16 KiB and an 8 KiB ROM to avoid
            # Gowin rounding a 24 KiB monolithic memory up to 32 KiB.
            platform.bios_rom = self.rom.mem

        self.ddrphy = GW5DDRPHY(platform.request("ddram"), sys_clk_freq=SYS_HZ,
            nphases=2, dll_off=True)
        self.ddrphy.settings.rtt_nom = "disabled"
        self.comb += [
            self.crg.phy_stop.eq(self.ddrphy.init.stop),
            self.crg.phy_reset.eq(self.ddrphy.init.reset),
        ]
        dram_options = {}
        if with_hdmi_console and with_ethernet:
            # Share each command scheduler across two banks and use a short queue.
            dram_options["controller_settings"] = ControllerSettings(
                nbankmachines=4, cmd_buffer_depth=1)
        self.add_sdram("sdram", phy=self.ddrphy,
            module=F60C1A0002(SYS_HZ, "1:2"), l2_cache_size=0, **dram_options)
        if with_ethernet:
            self.add_board_ethernet(platform)
        if with_hdmi:
            self.hdmi_phy = VideoGowinHDMIPHY(platform.request("hdmi"), clock_domain="hdmi")
            if with_hdmi_console:
                self.add_fixed_framebuffer()
            else:
                self.hdmi_colorbars = HDMIColorBars(self.hdmi_phy.sink)


    def add_fixed_framebuffer(self):
        width, height = 640, 480
        region = self._get_video_framebuffer_region("video_framebuffer", width * height * 2)
        self.bus.add_region("video_framebuffer", region)
        self.video_framebuffer_vtg = FixedVideoTiming()
        port = self.sdram.crossbar.get_port(mode="read", data_width=32)
        self.video_framebuffer = VideoFrameBuffer(port, hres=width, vres=height,
            base=region.origin, fifo_depth=512, clock_domain="hdmi", format="rgb565")
        video = self.video_framebuffer.source
        sink = self.hdmi_phy.sink
        self.comb += [
            self.video_framebuffer_vtg.source.connect(self.video_framebuffer.vtg_sink),
            video.connect(sink, omit={"hsync", "vsync"}),
            sink.hsync.eq(~video.hsync),
            sink.vsync.eq(~video.vsync),
        ]
        self.add_constant("VIDEO_FRAMEBUFFER_BASE", region.origin)
        self.add_constant("VIDEO_FRAMEBUFFER_HRES", width)
        self.add_constant("VIDEO_FRAMEBUFFER_VRES", height)
        self.add_constant("VIDEO_FRAMEBUFFER_DEPTH", 16)

    def add_board_ethernet(self, platform):
        from liteeth.phy.common import LiteEthPHYHWReset
        from liteeth.phy.parallel.rgmii.gw5 import LiteEthPHYRGMII

        pads = platform.request("eth")
        clocks = platform.request("eth_clocks")
        self.eth_reset = LiteEthPHYHWReset(cycles=SYS_HZ // 50)
        self.comb += pads.reset_n.eq(~self.eth_reset.reset)
        # The carrier straps the RTL8211F to supply both RGMII clock delays.
        self.ethphy0 = LiteEthPHYRGMII(clocks, pads, with_hw_init_reset=False,
            tx_delay=0, rx_delay=0)
        self.mem_map["ethmac0"] = 0xb0000000
        # Numbered CSRs expose the MAC to Linux while keeping BIOS boot on UART.
        self.add_ethernet(name="ethmac0", phy=self.ethphy0, data_width=32,
            nrxslots=1, ntxslots=1, txslots_write_only=True,
            with_timing_constraints=False)
        platform.add_period_constraint(clocks.rx, 8.0)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path, default=Path("build/acg525_v2"))
    video_mode = parser.add_mutually_exclusive_group()
    video_mode.add_argument("--hdmi", action="store_true", help="Enable the HDMI color-bar generator")
    video_mode.add_argument("--hdmi-console", action="store_true", help="Enable the HDMI framebuffer")
    parser.add_argument("--ethernet", action="store_true", help="Enable the board Gigabit MAC")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--generate-only", action="store_true", help="Skip BIOS compilation and Gowin EDA")
    mode.add_argument("--bios-only", action="store_true", help="Build the BIOS and emit the Gowin project")
    args = parser.parse_args()

    out = args.output_dir.resolve()
    builder = Builder(ACG525V2SoC(with_hdmi=args.hdmi, with_hdmi_console=args.hdmi_console, with_ethernet=args.ethernet), output_dir=str(out), csr_json=str(out / "csr.json"),
        csr_csv=str(out / "csr.csv"), bios_console="lite" if args.hdmi_console else "full", bios_lto=args.hdmi_console,
        compile_software=not args.generate_only, integrated_rom_auto_size=not args.hdmi_console)
    build_name = ("acg525_v2_hdmi_console" if args.hdmi_console else
        "acg525_v2_hdmi" if args.hdmi else "acg525_v2")
    if args.ethernet:
        build_name += "_ethernet"
    builder.build(build_name=build_name, run=not (args.generate_only or args.bios_only))


if __name__ == "__main__":
    main()
