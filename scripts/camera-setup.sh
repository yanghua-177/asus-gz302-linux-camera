#!/usr/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
kernel=7.3.11-300.fc45.x86_64
state=/var/lib/gz302-fedora-camera
key="$state/module.key"
certificate="$state/module.der"
modules="/usr/lib/modules/$kernel/updates/gz302-fedora-camera"
conf=/etc/dracut.conf.d/81-gz302-fedora-camera.conf
firmware=/usr/lib/firmware/amdgpu
image="/boot/initramfs-$kernel.img"
backup="$state/original-initramfs.img"
sign_file="/usr/src/kernels/$kernel/scripts/sign-file"
names=( amdgpu amd_isp4 amd_isp4_capture ov13b10 )

fail() { printf '%s\n' "$*" >&2; exit 1; }
usage() {
    cat <<USAGE
Usage:
  $0 check MODULE-DIRECTORY FIRMWARE-DIRECTORY
  sudo $0 enroll
  sudo $0 install MODULE-DIRECTORY FIRMWARE-DIRECTORY
  sudo $0 uninstall
USAGE
}

[[ $(uname -m) == x86_64 ]] || fail 'This release is for x86_64.'
[[ $(cat /sys/class/dmi/id/board_name) == GZ302EA ]] || fail 'This release is for the ASUS GZ302EA.'
action=${1:-}
if [[ "$action" == install || "$action" == check ]]; then
    (( $# == 3 )) || { usage; exit 2; }
    module_input=$(realpath -- "$2")
    firmware_input=$(realpath -- "$3")
    [[ -f "$module_input/SHA256SUMS" ]] || fail 'Missing Release module checksums.'
    for name in "${names[@]}"; do
        file="$module_input/$name.ko"
        [[ -f "$file" && ! -L "$file" ]] || fail "Missing regular module $file."
        [[ $(modinfo -F name "$file") == "$name" ]] || fail "Incorrect module name in $file."
        [[ $(modinfo -F vermagic "$file") == "$kernel "* ]] || fail "Wrong kernel ABI in $file."
        [[ -z $(modinfo -F signer "$file") ]] || fail "Expected an unsigned module in $file."
    done
    cmp -s <(cd "$module_input" && sha256sum amdgpu.ko amd_isp4.ko amd_isp4_capture.ko ov13b10.ko) \
        "$module_input/SHA256SUMS" || fail 'Module files do not match their Release checksums.'
    (cd "$firmware_input" && sha256sum --check "$repo/scripts/firmware.sha256")
    if [[ "$action" == check ]]; then
        printf 'Four unsigned modules for %s and five local firmware files verified.\n' "$kernel"
        exit 0
    fi
else
    (( $# == 1 )) || { usage; exit 2; }
fi
[[ $EUID == 0 ]] || fail 'This operation requires sudo.'

key_is_enrolled() {
    local subject fingerprint
    subject=$(openssl x509 -in "$certificate" -inform DER -noout -fingerprint -sha1)
    fingerprint=${subject#*=}
    mokutil --list-enrolled | awk -v fp="$fingerprint" '
        tolower($0) ~ /sha1 fingerprint:/ && tolower($NF)==tolower(fp) { found=1 }
        END {exit !found}
    '
}

case "$action" in
    enroll)
        install -d -m 0700 "$state"
        if [[ ! -e "$key" && ! -e "$certificate" ]]; then
            (
                umask 077
                openssl req -new -x509 -newkey rsa:3072 -nodes -sha256 -days 3650 \
                    -subj '/CN=GZ302 Fedora Camera Module Signing/' \
                    -addext 'basicConstraints=critical,CA:FALSE' \
                    -addext 'keyUsage=critical,digitalSignature' \
                    -addext 'extendedKeyUsage=codeSigning,1.3.6.1.4.1.2312.16.1.2' \
                    -outform DER -keyout "$key" -out "$certificate"
            )
        fi
        [[ -f "$key" && -f "$certificate" ]] || fail "Incomplete signing key in $state."
        if key_is_enrolled; then
            echo 'The local key is already enrolled.'
        else
            echo 'Choose a temporary enrollment password. You will need it in MOK Manager at reboot.'
            mokutil --import "$certificate"
            mokutil --timeout 60
            echo 'Enrollment requested. Reboot, complete Enroll MOK, then run install.'
        fi
        exit 0
        ;;
    install) ;;
    uninstall)
        [[ -f "$state/installed" && -f "$backup" ]] || fail 'No installation managed by this script.'
        # Restore the stock boot image before removing any module files.
        candidate=$(mktemp --tmpdir=/boot .gz302-camera.XXXXXXXX)
        cp -a -- "$backup" "$candidate"
        mv -T -- "$candidate" "$image"
        for name in "${names[@]}"; do
            [[ ! -f "$modules/$name.ko" ]] || unlink -- "$modules/$name.ko"
        done
        [[ ! -d "$modules" ]] || rmdir -- "$modules"
        [[ ! -f "$conf" ]] || unlink -- "$conf"
        while read -r digest file; do
            path="$firmware/$file"
            if [[ -f "$path" && $(sha256sum < "$path" | cut -d ' ' -f 1) == "$digest" ]]; then
                unlink -- "$path"
            fi
        done < "$repo/scripts/firmware.sha256"
        depmod "$kernel"
        unlink -- "$state/installed"
        unlink -- "$backup"
        echo 'Stock startup image restored. Reboot to unload the camera drivers.'
        exit 0
        ;;
    *) usage; exit 2 ;;
esac

[[ $(uname -r) == "$kernel" ]] || fail "Boot $kernel first."
[[ $(basename "$(grubby --default-kernel)") == "vmlinuz-$kernel" ]] || fail "The default boot entry must select $kernel."
[[ -f "$image" && -x "$sign_file" ]] || fail "Install kernel-devel-$kernel and ensure the stock boot image exists."
[[ -f "$key" && -f "$certificate" ]] && key_is_enrolled || fail 'Run enroll and complete MOK Manager first.'
for path in "$modules" "$conf" "$backup" "$state/installed"; do
    [[ ! -e "$path" ]] || fail "An installation already uses $path."
done
while read -r _ file; do
    [[ ! -e "$firmware/$file" ]] || fail "Existing firmware $file must be handled before installation."
done < "$repo/scripts/firmware.sha256"
for name in "${names[@]}"; do
    [[ $(modinfo -k "$kernel" -F filename "$name") == */kernel/* ]] || fail "An existing override supplies $name."
done

work=$(mktemp -d)
candidate=
started=false
done_installing=false
rollback() {
    local status=$?
    if "$started" && ! "$done_installing"; then
        if [[ -f "$backup" ]]; then
            cp -a -- "$backup" "$image"
            unlink -- "$backup"
        fi
        [[ ! -e "$state/installed" ]] || unlink -- "$state/installed"
        [[ ! -f "$conf" ]] || unlink -- "$conf"
        for name in "${names[@]}"; do
            [[ ! -f "$modules/$name.ko" ]] || unlink -- "$modules/$name.ko"
        done
        [[ ! -d "$modules" ]] || rmdir -- "$modules"
        while read -r _ file; do
            [[ ! -f "$firmware/$file" ]] || unlink -- "$firmware/$file"
        done < "$repo/scripts/firmware.sha256"
        depmod "$kernel"
    fi
    [[ -z "$candidate" || ! -f "$candidate" ]] || unlink -- "$candidate"
    python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1])' "$work"
    return "$status"
}
trap rollback EXIT

started=true
install -d -m 0755 "$modules"
for name in "${names[@]}"; do
    install -m 0644 "$module_input/$name.ko" "$modules/$name.ko"
    "$sign_file" sha512 "$key" "$certificate" "$modules/$name.ko"
done
while read -r _ file; do
    install -m 0644 "$firmware_input/$file" "$firmware/$file"
    restorecon "$firmware/$file"
done < "$repo/scripts/firmware.sha256"
restorecon -R "$modules"
depmod "$kernel"
for name in "${names[@]}"; do
    [[ $(realpath "$(modinfo -k "$kernel" -F filename "$name")") == "$modules/$name.ko" ]]
    [[ $(modinfo -k "$kernel" -F signer "$name") == 'GZ302 Fedora Camera Module Signing' ]]
done

printf '%s\n' 'softdep amdgpu pre: amd_isp4' > "$state/modprobe.conf"
cat > "$work/dracut.conf" <<'CONFIG'
if [[ ${kernel:-} == 7.3.11-300.fc45.x86_64 ]]; then
    force_drivers+=" amd_isp4 ov13b10 amdgpu amd_isp4_capture "
    install_items+=" /usr/lib/firmware/amdgpu/gz302-isp_4_1_1.bin "
    include_src=( "${include_src[@]}" "/var/lib/gz302-fedora-camera/modprobe.conf" )
    include_target=( "${include_target[@]}" "/etc/modprobe.d/gz302-fedora-camera.conf" )
fi
CONFIG
install -m 0644 "$work/dracut.conf" "$conf"
restorecon "$conf"
dracut "$work/camera.img" "$kernel"
lsinitrd "$work/camera.img" > "$work/contents"
for name in "${names[@]}"; do
    path=$(awk -v name="$name" '$NF ~ ("/updates/gz302-fedora-camera/" name "\\.ko$") {print $NF}' "$work/contents")
    [[ -n "$path" && "$path" != *$'\n'* ]]
    lsinitrd -f "$path" "$work/camera.img" > "$work/$name.ko"
    cmp -s "$modules/$name.ko" "$work/$name.ko"
done
grep -Fq 'etc/modprobe.d/gz302-fedora-camera.conf' "$work/contents"
grep -Fq 'usr/lib/firmware/amdgpu/gz302-isp_4_1_1.bin' "$work/contents"

candidate=$(mktemp --tmpdir=/boot .gz302-camera.XXXXXXXX)
install -m 0600 "$work/camera.img" "$candidate"
cp -a -- "$image" "$backup"
printf '%s\n' "$kernel" > "$state/installed"
mv -T -- "$candidate" "$image"
restorecon "$image"
done_installing=true
echo 'Installed for the default Fedora boot. Reboot to use the rear camera.'
