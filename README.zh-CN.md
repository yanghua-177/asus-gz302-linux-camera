# 幻 X 2025 GZ302EA 后置摄像头的 Fedora 驱动

这是华硕 ROG Flow Z13 GZ302EA 的试验性驱动，已在 **Fedora 45 x86_64、内核 `7.3.11-300.fc45.x86_64`** 实测。Secure Boot 开启时，后摄成功读取了两次 1080p 视频流。预编译模块会在你的电脑上用本机密钥签名。驱动包含试验版 AMDGPU，请保留一个可以从 GRUB 启动的 Fedora 原版内核。

## 安装

1. 用 `uname -r` 和 `cat /sys/class/dmi/id/board_name` 确认内核版本和机型。当前默认启动项也必须使用这个内核。
2. 安装工具：

   ```bash
   sudo dnf install curl 7zip python3-unicorn xz zstd openssl mokutil dracut grubby kernel-devel-7.3.11-300.fc45.x86_64
   ```

3. 从 [Release](https://github.com/yanghua-177/gz302-fedora-camera/releases/tag/v0.1.0) 下载预编译包和 `SHA256SUMS`。在下载目录里校验并解压：

   ```bash
   grep '  gz302-camera-7.3.11-300.fc45.x86_64.tar.xz$' SHA256SUMS | sha256sum --check
   tar -xf gz302-camera-7.3.11-300.fc45.x86_64.tar.xz
   ```

4. 在仓库目录运行下面的命令。把示例里的二进制目录换成实际解压路径：

   ```bash
   ./scripts/extract-firmware.sh "$HOME/.cache/gz302-camera-firmware"
   ./scripts/camera-setup.sh check /path/to/gz302-camera-7.3.11-300.fc45.x86_64 "$HOME/.cache/gz302-camera-firmware"
   sudo ./scripts/camera-setup.sh enroll
   ```

5. 首次登记签名证书时，终端会请你设置临时密码。重启后在 MOK Manager 选择 **Enroll MOK → Continue → Yes**，输入该密码。再进 Fedora 后执行：

   ```bash
   sudo ./scripts/camera-setup.sh install /path/to/gz302-camera-7.3.11-300.fc45.x86_64 "$HOME/.cache/gz302-camera-firmware"
   ```

   重启后在相机应用里选择 **ASUS 13M AF webcam**。有些 V4L2 工具会显示 **Preview**。

## 恢复和升级

如果试验驱动影响显示，在 GRUB 中选择保留的另一版 Fedora 原版内核，然后运行 `sudo ./scripts/camera-setup.sh uninstall` 并重启。安装脚本保留原启动镜像用于恢复，无需关闭 Secure Boot。新版内核需要单独移植和重新编译，Fedora 的内核更新可照常进行。

固件由脚本从 Microsoft Update Catalog 的官方驱动包下载、校验并在本机生成。仓库和 Release 不含固件或签名私钥。源码重建方式和许可见[英文说明](README.md)。
