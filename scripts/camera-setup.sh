#!/usr/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
source "$repo/scripts/kernel-profile.sh"
kernel=$(uname -r)
if [[ ${1:-} == uninstall && $# == 2 ]]; then
    kernel=$2
    set -- uninstall
fi
kernel_profile "$kernel" || { echo "Unsupported kernel $kernel" >&2; exit 1; }
state=/var/lib/gz302-fedora-camera
keydir=$state
signer='GZ302 Fedora Camera Module Signing'
if [[ ${1:-} == install && ${GZ302_KEYDIR:-} == /var/lib/gz302-camera-test ]]; then
    keydir=/var/lib/gz302-camera-test
    signer='GZ302 Camera Test Module Signing'
fi
key="$keydir/module.key"
certificate="$keydir/module.der"
modules="/usr/lib/modules/$kernel/updates/gz302-fedora-camera"
firmware=/usr/lib/firmware/amdgpu
image="/boot/initramfs-$kernel.img"
record="$state/$kernel"
conf="/etc/dracut.conf.d/81-gz302-fedora-camera-$kernel.conf"
if [[ $kernel == 7.3.11-300.fc45.x86_64 ]]; then
    record=$state
    conf=/etc/dracut.conf.d/81-gz302-fedora-camera.conf
fi
backup="$record/original-initramfs.img"
sign_file="/usr/src/kernels/$kernel/scripts/sign-file"
names=( amdgpu amd_isp4 amd_isp4_capture ov13b10 )

fail() { printf '%s\n' "$*" >&2; exit 1; }
usage() {
    cat <<USAGE
Usage:
  $0 check MODULE-DIRECTORY FIRMWARE-DIRECTORY
  sudo $0 enroll
  sudo $0 install MODULE-DIRECTORY FIRMWARE-DIRECTORY
  sudo $0 uninstall [KERNEL-RELEASE]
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
    local directory enrolled result=1
    directory=$(mktemp -d) || return 1
    if (cd "$directory" && mokutil --export); then
        for enrolled in "$directory"/*.der; do
            if cmp -s "$enrolled" "$certificate"; then
                result=0
                break
            fi
        done
    fi
    rm -rf -- "$directory"
    return "$result"
}

exec 9>/run/gz302-camera.lock
flock 9

remove_unused_firmware() {
    [[ ! -e "$state/external-firmware" ]] || return 0
    if [[ -f "$state/installed" ]] || compgen -G "$state/*/installed" >/dev/null; then
        return
    fi
    while read -r digest file; do
        path="$firmware/$file"
        if [[ -f "$path" && $(sha256sum < "$path" | cut -d ' ' -f 1) == "$digest" ]]; then
            unlink -- "$path"
        fi
    done < "$repo/scripts/firmware.sha256"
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
        [[ -d /usr/lib/modules/$kernel && -f "$image" ]] || fail "Missing boot files for $kernel."
        [[ -f "$record/installed" && -f "$backup" ]] || fail 'No installation managed by this script.'
        # Restore the stock boot image before removing any module files.
        candidate=$(mktemp --tmpdir=/boot .gz302-camera.XXXXXXXX)
        cp -a -- "$backup" "$candidate"
        mv -T -- "$candidate" "$image"
        for name in "${names[@]}"; do
            [[ ! -f "$modules/$name.ko" ]] || unlink -- "$modules/$name.ko"
        done
        [[ ! -d "$modules" ]] || rmdir -- "$modules"
        [[ ! -f "$conf" ]] || unlink -- "$conf"
        depmod "$kernel"
        unlink -- "$record/installed"
        unlink -- "$backup"
        remove_unused_firmware
        echo 'Stock startup image restored. Reboot to unload the camera drivers.'
        exit 0
        ;;
    *) usage; exit 2 ;;
esac

[[ $(uname -r) == "$kernel" ]] || fail "Boot $kernel first."
[[ $(basename "$(grubby --default-kernel)") == "vmlinuz-$kernel" ]] || fail "The default boot entry must select $kernel."
[[ -f "$image" && -x "$sign_file" ]] || fail "Install kernel-devel-$kernel and ensure the stock boot image exists."
[[ -f "$key" && -f "$certificate" ]] && key_is_enrolled || fail 'Run enroll and complete MOK Manager first.'
for path in "$modules" "$conf" "$backup" "$record/installed"; do
    [[ ! -e "$path" ]] || fail "An installation already uses $path."
done
install -d -m 0700 "$state"
shared=false
while read -r _ file; do
    if [[ -e "$firmware/$file" || -L "$firmware/$file" ]]; then
        shared=true
    fi
done < "$repo/scripts/firmware.sha256"
if "$shared"; then
    (cd "$firmware" && sha256sum -c "$repo/scripts/firmware.sha256")
    if [[ ! -f "$state/installed" ]] && ! compgen -G "$state/*/installed" >/dev/null; then
        touch "$state/external-firmware"
    fi
else
    rm -f "$state/external-firmware"
fi
for name in "${names[@]}"; do
    [[ $(modinfo -k "$kernel" -F filename "$name") == */kernel/* ]] || fail "An existing override supplies $name."
done

work=$(mktemp -d /var/tmp/gz302-install.XXXXXXXX)
candidate=
started=false
done_installing=false
rollback() {
    local status=$?
    if "$started" && ! "$done_installing"; then
        rm -f "$backup.partial"
        if [[ -f "$backup" ]]; then
            restore=$(mktemp --tmpdir=/boot .gz302-restore.XXXXXXXX)
            cp -a -- "$backup" "$restore"
            mv -T "$restore" "$image"
            unlink -- "$backup"
        fi
        [[ ! -e "$record/installed" ]] || unlink -- "$record/installed"
        [[ ! -f "$conf" ]] || unlink -- "$conf"
        for name in "${names[@]}"; do
            [[ ! -f "$modules/$name.ko" ]] || unlink -- "$modules/$name.ko"
        done
        [[ ! -d "$modules" ]] || rmdir -- "$modules"
        remove_unused_firmware
        depmod "$kernel"
    fi
    [[ -z "$candidate" || ! -f "$candidate" ]] || unlink -- "$candidate"
    python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1])' "$work"
    return "$status"
}
trap rollback EXIT
trap 'exit 1' HUP INT TERM

install -d -m 0700 "$record"
started=true
install -d -m 0755 "$modules"
for name in "${names[@]}"; do
    install -m 0644 "$module_input/$name.ko" "$modules/$name.ko"
    "$sign_file" sha512 "$key" "$certificate" "$modules/$name.ko"
done
while read -r _ file; do
    "$shared" && continue
    install -m 0644 "$firmware_input/$file" "$firmware/$file"
    restorecon "$firmware/$file"
done < "$repo/scripts/firmware.sha256"
restorecon -R "$modules"
depmod "$kernel"
for name in "${names[@]}"; do
    [[ $(realpath "$(modinfo -k "$kernel" -F filename "$name")") == "$modules/$name.ko" ]]
    [[ $(modinfo -k "$kernel" -F signer "$name") == "$signer" ]]
done

printf '%s\n' 'softdep amdgpu pre: amd_isp4' > "$state/modprobe.conf"
cat > "$work/dracut.conf" <<'CONFIG'
if [[ ${kernel:-} == @KERNEL@ ]]; then
    force_drivers+=" amd_isp4 ov13b10 amdgpu amd_isp4_capture "
    install_items+=" /usr/lib/firmware/amdgpu/gz302-isp_4_1_1.bin "
    include_src=( "${include_src[@]}" "/var/lib/gz302-fedora-camera/modprobe.conf" )
    include_target=( "${include_target[@]}" "/etc/modprobe.d/gz302-fedora-camera.conf" )
fi
CONFIG
sed -i "s/@KERNEL@/$kernel/" "$work/dracut.conf"
install -m 0644 "$work/dracut.conf" "$conf"
restorecon "$conf"
if [[ ${GZ302_TRIAL:-} == "/boot/gz302-$kernel.img" ]]; then
    cp -- "$GZ302_TRIAL" "$work/camera.img"
else
    dracut "$work/camera.img" "$kernel"
fi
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
cp -a -- "$image" "$backup.partial"
mv -T "$backup.partial" "$backup"
printf '%s\n' "$kernel" > "$record/installed"
mv -T -- "$candidate" "$image"
restorecon "$image"
done_installing=true
echo 'Installed for the default Fedora boot. Reboot to use the rear camera.'
