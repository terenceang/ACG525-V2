#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# LiteX's public RV32 kernel and rootfs for initial serial bring-up.
url=https://github.com/litex-hub/linux-on-litex-vexriscv/files/8331338/linux_2022_03_23.zip
curl -fLsS "$url" -o "$work_dir/linux.zip"
(
    cd "$work_dir"
    echo '9ad7a043ce941024ccdcb08edcf0d627da0577a40be90579acb448c6b07fab48  linux.zip' | sha256sum -c
)
unzip -p "$work_dir/linux.zip" Image > "$work_dir/Image"
unzip -p "$work_dir/linux.zip" rootfs.cpio | gzip -n > "$work_dir/rootfs.cpio.gz"

sbi_build="$PWD/build/opensbi"
mkdir -p "$sbi_build"
make -C upstream/opensbi -j"${ACG525_BUILD_JOBS:-4}" O="$sbi_build" \
    PLATFORM=litex/vexriscv CROSS_COMPILE="${CROSS_COMPILE:-riscv64-unknown-elf-}" \
    PLATFORM_RISCV_XLEN=32 PLATFORM_RISCV_ISA=rv32ima_zicsr_zifencei
cp "$sbi_build/platform/litex/vexriscv/firmware/fw_jump.bin" "$work_dir/"
.venv/bin/python prepare_boot.py "${1:-build/acg525_v2/csr.json}" "$work_dir" --output-dir boot
