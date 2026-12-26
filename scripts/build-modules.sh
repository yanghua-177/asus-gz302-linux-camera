#!/usr/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
kernel=${KERNEL_RELEASE:-$(uname -r)}
source "$repo/scripts/kernel-profile.sh"
kernel_profile "$kernel" || { echo "No patch profile for $kernel" >&2; exit 1; }
headers="/usr/src/kernels/$kernel"
package="kernel-devel-$kernel"
srpm_name="kernel-${kernel%.x86_64}.src.rpm"
[[ $(rpm -qf --qf '%{SOURCERPM}' "$headers/Module.symvers") == "$srpm_name" ]] || {
    echo "Install matching $package" >&2; exit 1;
}
export LC_ALL=C
if (( $# < 1 || $# > 2 )); then
    echo "Usage: $0 EMPTY-OUTPUT-DIRECTORY [FEDORA-KERNEL-SOURCE-RPM]" >&2
    exit 2
fi
[[ -e $headers/Module.symvers ]] || { echo "Install kernel-devel-$kernel first." >&2; exit 1; }
out=$(realpath -m -- "$1")
mkdir -p -- "$out"
[[ -z $(ls -A -- "$out") ]] || { echo "Output directory must be empty." >&2; exit 1; }
work=$(mktemp -d "${TMPDIR:-/var/tmp}/gz302.XXXXXXXX")
trap 'python3 -c "import shutil,sys; shutil.rmtree(sys.argv[1])" "$work"' EXIT
srpm="$work/kernel.src.rpm"
if (( $# == 2 )); then
    cp -- "$2" "$srpm"
else
    dnf --repo=fedora-source --repo=updates-source download --destdir="$work" "${srpm_name%.rpm}"
    mv -- "$work/$srpm_name" "$srpm"
fi
rpmkeys --checksig --verbose "$srpm" > "$work/signature"
grep -Eq 'signature, .*: OK$' "$work/signature" || { echo "Trusted RPM signature required" >&2; exit 1; }
[[ $(rpm -qp --qf '%{NAME}-%{VERSION}-%{RELEASE}.src.rpm' "$srpm") == "$srpm_name" ]]
if [[ $kernel == 7.3.11-300.fc45.x86_64 ]]; then
    echo "0372a0b3ff937c5a788fefb0f3290a51964597c54ceb5da99c39daa45ef32201  $srpm" | sha256sum -c
fi
echo "Building for $kernel from $srpm_name"

mkdir "$work/source" "$work/kernel" "$work/camera"
(cd "$work/source" && rpm2cpio "$srpm" | cpio --extract --make-directories --quiet "linux-$version.tar.xz" "./linux-$version.tar.xz")
tar -xf "$work/source/linux-$version.tar.xz" -C "$work/kernel" --strip-components=1
git -C "$work/kernel" apply --check "$patch"
git -C "$work/kernel" apply "$patch"

# The input tarball carries the upstream Linux sources. Fedora's exact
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
    [[ $(modinfo -F name "$module") == "$(basename "$module" .ko)" ]]
    [[ $(modinfo -F vermagic "$module") == "$kernel "* ]]
    [[ -z $(modinfo -F signer "$module") ]]
    strip --strip-debug --output-file "$out/${module##*/}" "$module"
done
(cd "$out" && sha256sum amdgpu.ko amd_isp4.ko amd_isp4_capture.ko ov13b10.ko > SHA256SUMS)
