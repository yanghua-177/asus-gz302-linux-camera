#!/usr/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
dest="$HOME/.local/lib/asus-gz302-linux-camera"
units="$HOME/.config/systemd/user"
[[ $EUID != 0 ]] || { echo "Run as your desktop user." >&2; exit 1; }
case ${1:-} in
    enable)
        install -Dm755 -t "$dest/scripts" "$repo"/scripts/{kernel-profile,build-modules,rebuild}.sh
        install -Dm644 -t "$dest/patches" "$repo"/patches/*.patch
        install -Dm644 -t "$units" "$repo"/systemd/gz302-camera.{service,path,timer}
        systemctl --user daemon-reload
        systemctl --user enable --now gz302-camera.{path,timer}
        systemctl --user start --no-block gz302-camera.service
        ;;
    disable)
        systemctl --user disable --now gz302-camera.{path,timer}
        systemctl --user stop gz302-camera.service
        ;;
    *) echo "Usage: $0 enable|disable" >&2; exit 2 ;;
esac
