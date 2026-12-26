#!/usr/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)

if (( $# != 1 && $# != 3 )); then
    echo "Usage: $0 EMPTY-OUTPUT-DIRECTORY [AMD-1566.cab SENSOR-1443.cab]" >&2
    exit 2
fi
out=$(realpath -m -- "$1")
mkdir -p -- "$out"
[[ -z $(ls -A -- "$out") ]] || { echo "Output directory must be empty." >&2; exit 1; }
python3 -c 'import unicorn' || { echo "Install Fedora python3-unicorn first." >&2; exit 1; }
work=$(mktemp -d)
trap 'python3 -c "import shutil,sys; shutil.rmtree(sys.argv[1])" "$work"' EXIT
mkdir "$work/input"
if (( $# == 3 )); then
    cp -- "$2" "$work/amd.cab"
    cp -- "$3" "$work/sensor.cab"
else
    curl --proto '=https' --fail --location --retry 3 --output "$work/amd.cab" \
        'https://catalog.s.download.windowsupdate.com/c/msdownload/update/driver/drvs/2026/08/0fb056e8-384d-44b9-b355-ee788cc592d5_d256f342b04674b255fbceaa9a25212e6b4573b0.cab'
    curl --proto '=https' --fail --location --retry 3 --output "$work/sensor.cab" \
        'https://catalog.s.download.windowsupdate.com/d/msdownload/update/driver/drvs/2026/10/95740fdb-26c6-4a52-ade0-9698ec936a12_d9896599e3acfb1c61756281ec8b577ee60d02a6.cab'
fi
(
    cd "$work"
    sha256sum --check --status <<'CHECKSUMS'
9d7deba4d6b9c0fed113a126597f85de7482619bb2b9c48a56d7b1e72de5f6f8  amd.cab
14e9c875533d584ff880a13de9410582f0a4853f7bce7a4f09020fe292658fce  sensor.cab
CHECKSUMS
)
7z e -y -o"$work/input" "$work/amd.cab" amdcamera.sys srx_h_isp_firmware_signed.ram >/dev/null
7z e -y -o"$work/input" "$work/sensor.cab" OV13B_3001_ROG_SRX.atb asm_OV13B.asm sensorOV13B.sys >/dev/null

input="$work/input"
tools="$repo/tools"
python3 "$tools/gen_script.py" "$input/amdcamera.sys" "$input/asm_OV13B.asm" "$work/gz302-ov13b-script.bin"
python3 "$tools/gen_phy_seq.py" "$input/amdcamera.sys" "$work/gz302-ov13b-phy-seq.bin"
python3 "$tools/gen_sensor_prop.py" "$input/sensorOV13B.sys" "$work/gz302-ov13b-sensor-prop.bin"

stock=/usr/lib/firmware/amdgpu/isp_4_1_1.bin
if [[ -r $stock.xz ]]; then
    xz -dc -- "$stock.xz" > "$work/stock.bin"
elif [[ -r $stock.zst ]]; then
    zstd -dc -- "$stock.zst" > "$work/stock.bin"
else
    cp -- "$stock" "$work/stock.bin"
fi
python3 "$tools/build_winfw.py" --linux-fw "$work/stock.bin" --windows-dir "$input" --out-dir "$work/isp" --tag srx_h
cp "$work/isp/isp_4_1_1_srx_h.bin" "$work/gz302-isp_4_1_1.bin"
cp -- "$input/OV13B_3001_ROG_SRX.atb" "$work/"
(cd "$work" && sha256sum --check "$repo/scripts/firmware.sha256")
while read -r _ name; do
    install -m 0644 -- "$work/$name" "$out/$name"
done < "$repo/scripts/firmware.sha256"
