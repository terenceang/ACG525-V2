#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause
"""Create a serial boot folder from the LiteX CSR map and Buildroot binaries."""

import argparse
import json
from pathlib import Path
import shutil
import struct
import subprocess

from litex.tools.litex_json2dts_linux import generate_dts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csr_json", type=Path)
    parser.add_argument("buildroot_images", type=Path, help="Buildroot output/images directory")
    parser.add_argument("--output-dir", type=Path, default=Path("boot"))
    args = parser.parse_args()

    try:
        soc = json.loads(args.csr_json.read_text())
        ram = soc["memories"]["main_ram"]
        sbi = soc["memories"]["opensbi"]
        kernel_base = ram["base"]
        if (kernel_base, sbi["base"]) != (0x40000000, 0x40f00000):
            raise ValueError("the CSR map does not match LiteX/VexRiscv OpenSBI's fixed addresses")

        if (soc["csr_bases"]["uart"], soc["memories"]["clint"]["base"],
                soc["memories"]["plic"]["base"]) != (0xf0001000, 0xf0010000, 0xf0c00000):
            raise ValueError("the UART, CLINT or PLIC address differs from the OpenSBI platform")

        dtb_base = 0x40ef0000
        rootfs_base = 0x41000000
        framebuffer = soc["memories"].get("video_framebuffer")
        ram_end = kernel_base + ram["size"]
        if framebuffer is not None:
            if not rootfs_base < framebuffer["base"] < framebuffer["base"] + framebuffer["size"] <= ram_end:
                raise ValueError("the HDMI framebuffer overlaps the boot images or exceeds DDR3")
            ram_end = framebuffer["base"]
        rootfs = args.buildroot_images / "rootfs.cpio.gz"
        kernel = args.buildroot_images / "Image"
        firmware = args.buildroot_images / "fw_jump.bin"
        for path, limit in (
            (kernel, dtb_base - kernel_base),
            (firmware, min(sbi["size"], rootfs_base - sbi["base"])),
            (rootfs, ram_end - rootfs_base),
        ):
            if not 0 < path.stat().st_size <= limit:
                raise ValueError(f"{path} does not fit its allocated memory region")
        with kernel.open("rb") as stream:
            header = stream.read(64)
        if len(header) != 64 or header[56:60] != b"RSC\x05":
            raise ValueError(f"{kernel} is not a raw RISC-V Linux Image")
        image_size, = struct.unpack_from("<Q", header, 16)
        if image_size > dtb_base - kernel_base:
            raise ValueError(f"{kernel} expands into the device tree region")
        with rootfs.open("rb") as stream:
            if stream.read(2) != b"\x1f\x8b":
                raise ValueError(f"{rootfs} is not a gzip archive")

        dts = generate_dts(soc, initrd_start=rootfs_base - kernel_base,
            initrd_size=rootfs.stat().st_size, initrd="enabled", root_device="ram0")
        if framebuffer is not None:
            # Keep the serial getty as the preferred /dev/console and enable
            # framebuffer console output on the active virtual terminal.
            dts = dts.replace("bootargs = \"console=liteuart", "bootargs = \"console=tty0 console=liteuart", 1)
            address = framebuffer["base"]
            dts += f"""
&{{/reserved-memory/framebuffer@{address:x}}} {{
    no-map;
}};
"""
        if "ethmac0" in soc["csr_bases"]:
            # LiteX's default DTS points at the PHY CSR bank. The GW5 PHY
            # places reset and delay controls before the two MDIO registers.
            ethphy = soc["csr_bases"]["ethphy0"]
            mdio = soc["csr_registers"]["ethphy0_mdio_w"]["addr"]
            dts = dts.replace(f"<0x{ethphy:x} 0x0a>", f"<0x{mdio:x} 0x08>", 1)
        dtb = subprocess.run(["dtc", "-I", "dts", "-O", "dtb"],
            input=dts.encode(), stdout=subprocess.PIPE, check=True).stdout
        if len(dtb) > sbi["base"] - dtb_base:
            raise ValueError("the device tree overlaps the OpenSBI region")

        out = args.output_dir
        out.mkdir(parents=True, exist_ok=True)
        (out / "rv32.dts").write_text(dts)
        (out / "rv32.dtb").write_bytes(dtb)
        shutil.copyfile(kernel, out / "Image")
        shutil.copyfile(rootfs, out / "rootfs.cpio.gz")
        shutil.copyfile(firmware, out / "opensbi.bin")
        # litex_term jumps to the address of the last entry after upload.
        images = {"Image": kernel_base, "rv32.dtb": dtb_base,
                  "rootfs.cpio.gz": rootfs_base, "opensbi.bin": sbi["base"]}
        if framebuffer is not None:
            # Start with a black screen once the UART loader transfers this
            # region and before Linux registers its framebuffer console.
            (out / "framebuffer.bin").write_bytes(bytes(framebuffer["size"]))
            images = {"framebuffer.bin": framebuffer["base"], **images}
        (out / "boot.json").write_text(json.dumps(
            {name: hex(address) for name, address in images.items()}, indent=2) + "\n")
    except (OSError, KeyError, ValueError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f"Boot preparation failed: {exc}\n")


if __name__ == "__main__":
    main()
