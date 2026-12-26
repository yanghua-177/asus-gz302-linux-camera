#!/usr/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
dest=/usr/local/libexec/gz302-camera
state=/var/lib/gz302-camera-auto
[[ $EUID == 0 ]] || { echo 'Run with sudo.' >&2; exit 1; }
case ${1:-} in
    disable)
        systemctl disable --now gz302-camera-auto.{timer,path}
        systemctl stop gz302-camera-auto.service
        "$dest/scripts/auto-install.py" cancel
        rm -f "$state/enabled"
        exit 0
        ;;
    enable) ;;
    *) echo "Usage: $0 enable|disable" >&2; exit 2 ;;
esac
install -d -m 0700 "$state"
[[ ! -e "$state/pending" ]] || { echo 'Complete or cancel the pending trial first.' >&2; exit 1; }
exec 8>"$state/lock"
flock -n 8 || { echo 'Camera update in progress.' >&2; exit 1; }
install -Dm755 -t "$dest/scripts" "$repo"/scripts/{auto-install.py,build-modules.sh,camera-setup.sh,kernel-profile.sh}
install -Dm644 -t "$dest/scripts" "$repo/scripts/firmware.sha256"
install -Dm644 -t "$dest/patches" "$repo"/patches/*.patch
install -Dm644 -t /etc/systemd/system "$repo"/systemd/gz302-camera-auto.{service,path,timer}
restorecon -R "$dest" "$state" /etc/systemd/system/gz302-camera-auto.*
flock -u 8
"$dest/scripts/auto-install.py" check
systemctl daemon-reload
systemd-analyze verify /etc/systemd/system/gz302-camera-auto.*
touch "$state/enabled"
systemctl enable --now gz302-camera-auto.{timer,path}
systemctl start gz302-camera-auto.service
systemctl is-active gz302-camera-auto.{timer,path}
echo 'GZ302 automatic signing, one-shot trial and promotion enabled.'
