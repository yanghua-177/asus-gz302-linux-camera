#!/usr/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
kernel=7.3.11-300.fc45.x86_64
headers="/usr/src/kernels/$kernel"
srpm_url=https://mirrors.tuna.tsinghua.edu.cn/fedora/updates/45/Everything/source/tree/Packages/k/kernel-7.3.11-300.fc45.src.rpm
srpm_sha256=0372a0b3ff937c5a788fefb0f3290a51964597c54ceb5da99c39daa45ef32201

if (( $# < 1 || $# > 2 )); then
    echo "Usage: $0 EMPTY-OUTPUT-DIRECTORY [FEDORA-KERNEL-SOURCE-RPM]" >&2
    exit 2
fi
[[ -e $headers/Module.symvers ]] || { echo "Install kernel-devel-$kernel first." >&2; exit 1; }
out=$(realpath -m -- "$1")
mkdir -p -- "$out"
[[ -z $(ls -A -- "$out") ]] || { echo "Output directory must be empty." >&2; exit 1; }
work=$(mktemp -d)
trap 'python3 -c "import shutil,sys; shutil.rmtree(sys.argv[1])" "$work"' EXIT
srpm="$work/kernel.src.rpm"
if (( $# == 2 )); then
    cp -- "$2" "$srpm"
else
    curl --proto '=https' --fail --location --retry 3 --output "$srpm" "$srpm_url"
fi
printf '%s  %s\n' "$srpm_sha256" "$srpm" | sha256sum --check --status
rpm --checksig "$srpm"

mkdir "$work/source" "$work/kernel" "$work/camera"
(cd "$work/source" && rpm2cpio "$srpm" | cpio --extract --make-directories --quiet 'linux-7.3.11.tar.xz' './linux-7.3.11.tar.xz')
tar -xf "$work/source/linux-7.3.11.tar.xz" -C "$work/kernel" --strip-components=1
git -C "$work/kernel" apply --check "$repo/patches/fedora-7.3.11-gz302-camera.patch"
git -C "$work/kernel" apply "$repo/patches/fedora-7.3.11-gz302-camera.patch"

# The input tarball carries the upstream 7.3.11 sources. Fedora's exact
# build configuration and exported symbol versions come from kernel-devel.
drivers="$work/kernel/drivers"
cp "$drivers"/media/platform/amd/isp4/*.[ch] "$work/camera/"
cp "$drivers/platform/x86/amd/amd_isp4.c" "$drivers/media/i2c/ov13b10.c" "$work/camera/"
cat > "$work/camera/Kbuild" <<'KBUILD'
obj-m := amd_isp4_capture.o ov13b10.o amd_isp4.o
amd_isp4_capture-y := isp4.o isp4_debug.o isp4_interface.o isp4_subdev.o isp4_video.o
KBUILD

jobs=${JOBS:-8}
gpu="$drivers/gpu/drm/amd/amdgpu"
make -j "$jobs" -C "$headers" M="$work/camera" modules
make -j "$jobs" -C "$headers" M="$gpu" modules
for module in "$gpu/amdgpu.ko" "$work/camera"/{amd_isp4,amd_isp4_capture,ov13b10}.ko; do
    [[ $(modinfo -F vermagic "$module") == "$kernel "* ]]
    [[ -z $(modinfo -F signer "$module") ]]
    strip --strip-debug --output-file "$out/${module##*/}" "$module"
done
(cd "$out" && sha256sum amdgpu.ko amd_isp4.ko amd_isp4_capture.ko ov13b10.ko > SHA256SUMS)
