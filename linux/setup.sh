#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

checkout() {
    local repository=$1 revision=$2
    local destination="upstream/${repository##*/}"
    if [[ ! -d "$destination/.git" ]]; then
        git init -q "$destination"
        git -C "$destination" remote add origin "https://github.com/$repository.git"
    fi
    if ! git -C "$destination" cat-file -e "$revision^{commit}" 2>/dev/null; then
        git -C "$destination" fetch -q --depth 1 origin "$revision"
    fi
    git -C "$destination" checkout -q --detach "$revision"
}

checkout m-labs/migen e19524c963a8342952840983047557707fbe0b6a
checkout enjoy-digital/litex 3a534cf553d82180e052693868dba7d2694b5614
checkout enjoy-digital/litedram 17c5b519091b4b13e53b3df00c9be17f70139ecd
checkout enjoy-digital/liteeth 9c0fae3f19bc4d9dbf261fb52d98a32c8236a2e6
checkout enjoy-digital/litesdcard 376330c56ab83362b2c01b409649c4acd2dda48c
checkout litex-hub/litespi 195be99b09bb9bf9fbadc49c899cd12762a770ec
checkout litex-hub/pythondata-cpu-vexriscv-smp 0b753ec77b18da33a056ff77c5b100309cfe6b59
checkout litex-hub/pythondata-software-compiler_rt 6eb76609c9627bf26635e57c63fb22cda7115887
checkout litex-hub/pythondata-software-picolibc 6a13ccce7c575b32c102dd9dc52178505b81fe39
checkout litex-hub/opensbi 84c6dc17f7d41c5c02760a5533d7268b57369837
git -C upstream/pythondata-software-picolibc submodule update --init --depth 1

python3 -m venv .venv
.venv/bin/python -m pip install meson ninja \
    -e upstream/migen -e upstream/litex -e upstream/litedram \
    -e upstream/liteeth -e upstream/litesdcard -e upstream/litespi \
    -e upstream/pythondata-cpu-vexriscv-smp \
    -e upstream/pythondata-software-compiler_rt \
    -e upstream/pythondata-software-picolibc
