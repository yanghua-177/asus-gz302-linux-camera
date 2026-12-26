# SPDX-License-Identifier: GPL-2.0-only
# Shared by the build, update scanner and installer.
kernel_profile() {
    [[ $1 =~ ^(7\.3(\.[0-9]+)?)-[0-9]+\.fc[0-9]+\.x86_64$ ]] || return 1
    version=${BASH_REMATCH[1]}
    patch="$repo/patches/fedora-7.3.11-gz302-camera.patch"
}
