#!/usr/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
source "$repo/scripts/kernel-profile.sh"
cache="${XDG_CACHE_HOME:-$HOME/.cache}/asus-gz302-linux-camera"
mkdir -p "$cache"
exec 9>"$cache/build.lock"
flock 9

build_target() (
    set -e
    kernel=$1
    kernel_profile "$kernel" || { echo "Unsupported kernel $kernel" >&2; exit 1; }
    revision=$(cd "$repo" && sha256sum scripts/{build-modules,kernel-profile}.sh "patches/${patch##*/}" | sha256sum | cut -d' ' -f1)
    target="$cache/$kernel"
    if [[ -f "$target/revision" && $(<"$target/revision") == "$revision" ]] &&
        (cd "$target" && sha256sum --check --status SHA256SUMS); then
        echo "Already built $target"
        exit 0
    fi
    stage=$(mktemp -d "$cache/.build.XXXXXXXX")
    trap 'rm -rf -- "$stage"' EXIT
    KERNEL_RELEASE="$kernel" "$repo/scripts/build-modules.sh" "$stage" "${@:2}"
    (cd "$stage" && sha256sum -c SHA256SUMS)
    echo "$revision" > "$stage/revision"
    if [[ -e "$target" ]]; then
        mv -T "$target" "$stage.old"
    fi
    if ! mv -T "$stage" "$target"; then
        [[ ! -d "$stage.old" ]] || mv -T "$stage.old" "$target"
        exit 1
    fi
    rm -rf -- "$stage.old"
    echo "Ready $target"
)

if [[ ${1:-} != --scan ]]; then
    build_target "${1:-$(uname -r)}" "${@:2}"
    exit 0
fi

# Run each build in a separate process so one failure cannot mask another.
status=0
for image in /usr/lib/modules/*/vmlinuz; do
    kernel=$(basename "$(dirname "$image")")
    kernel_profile "$kernel" || { echo "Skipping unsupported $kernel"; continue; }
    if [[ ! -f /usr/src/kernels/$kernel/Module.symvers ]]; then
        echo "Waiting for kernel-devel-$kernel"
        continue
    fi
    set +e
    build_target "$kernel"
    result=$?
    set -e
    if (( result != 0 )); then
        echo "Build failed for $kernel" >&2
        status=1
    fi
done
exit "$status"
