#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause
"""Create a serial boot folder from the LiteX CSR map and Buildroot binaries."""

import argparse
import json
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import zlib

from litex.tools.litex_json2dts_linux import generate_dts


def build_flash_image(soc, out, payloads, framebuffer):
    flash_boot_addr = soc["constants"]["flash_boot_address"]
    spiflash_mem = soc["memories"]["spiflash"]
    spiflash_end = spiflash_mem["base"] + spiflash_mem["size"]

    stage1_src = Path(__file__).resolve().parent / "flash_stage1.S"
    with tempfile.TemporaryDirectory() as tmp:
        elf = Path(tmp) / "stage1.elf"
        code_bin = Path(tmp) / "stage1.bin"
        subprocess.run([
            "riscv64-unknown-elf-gcc", "-march=rv32i", "-mabi=ilp32",
            "-nostdlib", "-Wl,-Ttext=0x40000000", str(stage1_src), "-o", str(elf),
        ], check=True)
        subprocess.run([
            "riscv64-unknown-elf-objcopy", "-O", "binary", str(elf), str(code_bin),
        ], check=True)
        code = code_bin.read_bytes()

    # Reserve 512 bytes for the relocated stage-1 loader + copy table,
    # preceded by LiteX flashboot()'s 8-byte [length][crc32] header.
    # Place the first payload (rv32.dtb) inside the first 64 KiB erase sector
    # so DTB/bootargs updates only need flashing 64 KiB (boot_flash_dtb.bin).
    stage1_slot = 512
    sector_size = 64 * 1024
    data_offset = 8 + stage1_slot  # 0x208, 4-byte aligned
    cursor = flash_boot_addr + data_offset

    table_entries = []
    if framebuffer is not None:
        fb_len = (framebuffer["size"] + 3) & ~3
        table_entries.append((0, framebuffer["base"], fb_len))

    blob_chunks = []
    for idx, (path, dst) in enumerate(payloads):
        raw = path.read_bytes()
        padded_len = (len(raw) + 3) & ~3
        table_entries.append((cursor, dst, padded_len))
        blob_chunks.append(raw + bytes(padded_len - len(raw)))
        cursor += padded_len
        if idx == 0:
            sector_end = flash_boot_addr + sector_size
            if cursor > sector_end:
                raise ValueError("first flash payload exceeds 64 KiB header sector")
            blob_chunks.append(bytes(sector_end - cursor))
            cursor = sector_end

    if cursor > spiflash_end:
        raise ValueError(f"flash image exceeds SPI NOR capacity (0x{cursor:x} > 0x{spiflash_end:x})")

    table_entries.append((0, 0, 0))
    table = b"".join(struct.pack("<III", src, dst, length) for src, dst, length in table_entries)
    stage1_payload = code + table
    if len(stage1_payload) > stage1_slot:
        raise ValueError(f"stage-1 flash loader exceeds {stage1_slot} bytes")
    stage1_padded = stage1_payload + bytes(stage1_slot - len(stage1_payload))
    stage1_crc = zlib.crc32(stage1_padded) & 0xffffffff
    header = struct.pack("<II", len(stage1_padded), stage1_crc)

    full_image = header + stage1_padded + b"".join(blob_chunks)
    flash_bin = out / "boot_flash.bin"
    flash_bin.write_bytes(full_image)
    (out / "boot_flash_dtb.bin").write_bytes(full_image[:sector_size])
    return flash_bin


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

        dts_soc = {
            **soc,
            "csr_bases": dict(soc["csr_bases"]),
            "csr_registers": dict(soc["csr_registers"]),
            "constants": dict(soc["constants"]),
        }
        # Only expose litespiflash to Linux if the SPI master CSRs exist; an
        # MMAP-only controller (with_master=False) hangs the litex,spiflash driver.
        if "spiflash" in dts_soc["csr_bases"] and "spiflash_master_status" not in dts_soc["csr_registers"]:
            del dts_soc["csr_bases"]["spiflash"]
        if "sdcard0" in dts_soc["csr_bases"] and "sdcard" not in dts_soc["csr_bases"]:
            dts_soc["csr_bases"]["sdcard"] = dts_soc["csr_bases"]["sdcard0"]
            for k, v in list(soc["csr_registers"].items()):
                if k.startswith("sdcard0_"):
                    dts_soc["csr_registers"]["sdcard" + k[len("sdcard0"):]] = v
            if "sdcard0_interrupt" in soc["constants"]:
                dts_soc["constants"]["sdcard_interrupt"] = soc["constants"]["sdcard0_interrupt"]
        dts = generate_dts(dts_soc, initrd_start=rootfs_base - kernel_base,
            initrd_size=rootfs.stat().st_size, initrd="enabled", root_device="ram0")
        if framebuffer is not None:
            # Output Linux boot logs to both HDMI (tty0) and USB serial
            # (liteuart), keeping interactive login on USB serial.
            dts = dts.replace("bootargs = \"console=liteuart", "bootargs = \"console=tty0 console=liteuart", 1)
            address = framebuffer["base"]
            dts += f"""
&{{/reserved-memory/framebuffer@{address:x}}} {{
    no-map;
}};
"""
        # On the 50 MHz 32-bit Wishbone CPU, the prebuilt CONFIG_HZ=250 kernel's
        # 4 ms hrtimer tick falls behind during heavy initcalls and livelocks in
        # hrtimer_interrupt() once riscv_clocksource is selected. Scaling
        # timebase-frequency to 200 MHz reduces the real tick rate to 62.5 Hz.
        dts = dts.replace("timebase-frequency = <50000000>;", "timebase-frequency = <200000000>;", 1)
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
        if "spiflash" in soc["memories"] and "flash_boot_address" in soc["constants"]:
            build_flash_image(soc, out, [
                (out / "rv32.dtb", dtb_base),
                (out / "Image", kernel_base),
                (out / "opensbi.bin", sbi["base"]),
                (out / "rootfs.cpio.gz", rootfs_base),
            ], framebuffer)
    except (OSError, KeyError, ValueError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f"Boot preparation failed: {exc}\n")


if __name__ == "__main__":
    main()
