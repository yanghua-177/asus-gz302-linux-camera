# ASUS GZ302EA rear camera on Linux

[中文安装说明](README.zh-CN.md)

An experimental Fedora port for the 13 MP OV13B10 rear camera in the ASUS ROG Flow Z13 GZ302EA. The release supports **Fedora 45 x86_64 with kernel `7.3.11-300.fc45.x86_64`**. The camera was tested on that machine with Secure Boot on, by capturing a 1920×1080 NV12 stream, closing it, and opening it a second time. The prebuilt modules are unsigned. The installer signs them with a key generated on the target machine.

These modules include an experimental replacement for AMDGPU. Keep a stock Fedora kernel available in GRUB. Use a local session for installation and reboot testing. This installer leaves Fedora's kernel updates and GRUB defaults alone.

## Automatic rebuilds on Fedora

Standard Fedora x86_64 7.3.x kernels are candidates for compilation. Only the exact release above has passed hardware testing. Other kernel families and distributions need separate ports. Each build checks the source RPM against the development package, verifies its signature, checks the patch and validates module names and kernel release. Run from the repository root.

```bash
sudo dnf install kernel-devel-matched git gcc make binutils cpio rpm elfutils-libelf-devel openssl-devel xz zstd
./scripts/autobuild.sh enable
journalctl --user -u gz302-camera.service -n 30
```

The systemd user service watches kernel and header directories while logged in. It also scans after login and every 30 minutes. Missing kernel-devel packages defer builds. Failed downloads and builds retry on the next scan. Repeat enable after updating this checkout to refresh the installed snapshot. Run `./scripts/autobuild.sh disable` to stop automation. Run `./scripts/rebuild.sh` for the running kernel or pass a full kernel release and an optional local source RPM for builds missing from mirrors.

The service stages unsigned modules. Follow the tool, firmware and MOK steps below before first installation. Boot the target kernel as default and use these commands to check and install the result. Installation replaces AMDGPU for this kernel. Keep a stock fallback. Each kernel has a separate boot image backup. From a fallback boot use `sudo ./scripts/camera-setup.sh uninstall TARGET-KERNEL-RELEASE`.

```bash
modules="${XDG_CACHE_HOME:-$HOME/.cache}/asus-gz302-linux-camera/$(uname -r)"
./scripts/camera-setup.sh check "$modules" "$HOME/.cache/gz302-camera-firmware"
sudo ./scripts/camera-setup.sh install "$modules" "$HOME/.cache/gz302-camera-firmware"
```

## Install the v0.1.0 prebuilt release

1. Confirm `uname -r` prints `7.3.11-300.fc45.x86_64` and that this is your normal Fedora boot entry. Confirm `cat /sys/class/dmi/id/board_name` prints `GZ302EA`.
2. Install the Fedora tools:

   ```bash
   sudo dnf install curl 7zip python3-unicorn xz zstd openssl mokutil dracut grubby kernel-devel-7.3.11-300.fc45.x86_64
   ```

3. Download `gz302-camera-7.3.11-300.fc45.x86_64.tar.xz` and `SHA256SUMS` from the [release](https://github.com/yanghua-177/asus-gz302-linux-camera/releases/tag/v0.1.0). In their download directory, check the archive and extract it:

   ```bash
   grep '  gz302-camera-7.3.11-300.fc45.x86_64.tar.xz$' SHA256SUMS | sha256sum --check
   tar -xf gz302-camera-7.3.11-300.fc45.x86_64.tar.xz
   ```

4. Run the following from a checkout of this repository. Replace `/path/to/gz302-camera-7.3.11-300.fc45.x86_64` with the extracted module directory. Firmware generation downloads two checked Microsoft Update Catalog driver packages and runs locally without root. The files can also be supplied to the script as two optional CAB arguments.

   ```bash
   ./scripts/extract-firmware.sh "$HOME/.cache/gz302-camera-firmware"
   ./scripts/camera-setup.sh check /path/to/gz302-camera-7.3.11-300.fc45.x86_64 "$HOME/.cache/gz302-camera-firmware"
   sudo ./scripts/camera-setup.sh enroll
   ```

5. Follow the terminal instructions if the key is new. Set a temporary enrollment password, reboot, choose **Enroll MOK → Continue → Yes**, enter the password, and reboot again. The signing key stays in a root-only directory on this computer. Leave Secure Boot enabled.
6. Install the modules and reboot:

   ```bash
   sudo ./scripts/camera-setup.sh install /path/to/gz302-camera-7.3.11-300.fc45.x86_64 "$HOME/.cache/gz302-camera-firmware"
   ```

   The installer checks the module ABI and rebuilds and inspects the initramfs before replacing the original. It keeps a backup under `/var/lib/gz302-fedora-camera`. On the next boot of this kernel, choose **ASUS 13M AF webcam** in the camera application. V4L2 may label the node **Preview**. Device numbers can change.

## Rollback

If the screen does not come up, boot an older stock Fedora kernel from GRUB. In a working session run `sudo ./scripts/camera-setup.sh uninstall` and reboot. This restores the backed-up startup image and removes the files installed by this project. The machine-local signing key remains available if you reinstall.

## Build from source

Install `git gcc make binutils cpio rpm elfutils-libelf-devel openssl-devel` and the exact `kernel-devel` RPM above. Use the released Fedora source RPM as the second argument or allow the script to download the matching RPM from Fedora source repositories. An empty output directory is required.

```bash
./scripts/build-modules.sh ./build/modules /path/to/kernel-7.3.11-300.fc45.src.rpm
```

The script checks the Fedora source RPM and applies [the Fedora port patch](patches/fedora-7.3.11-gz302-camera.patch). It uses the Fedora kernel build headers for the target configuration and ABI. To try a different kernel, port and verify the source changes against its exact source and headers. Substituting a kernel version in the install script does not make a module compatible.

## Sources and licensing

The original changes come from [Terminus-star/asus-gz302-ov13b10-isp4](https://github.com/Terminus-star/asus-gz302-ov13b10-isp4/tree/0762a82278b5e0f1a02a26e03685d99b98247cef). This port adds Fedora-specific wiring, a GZ302EA board match and a separate firmware filename, while retaining Fedora's stream-buffer locking. It uses a signed AMDGPU module with the original ACPI device ID. The firmware build follows [the hardware-verified 1566/1443 work by antitux](https://github.com/Terminus-star/asus-gz302-ov13b10-isp4/issues/3). See [NOTICE](NOTICE.md) for provenance.

The port and build scripts are distributed under [GPLv2](LICENSE), with the original per-file notices retained. The corresponding source for the Release consists of the Fedora source RPM provided as a Release asset, this repository at the release tag, and the patches and build scripts in that tag. Windows drivers, derived firmware, and machine signing keys are not part of the source repository or Release assets.
