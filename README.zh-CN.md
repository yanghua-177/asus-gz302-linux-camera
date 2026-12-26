# 幻 X 2025 GZ302EA 后置摄像头的 Linux 驱动

这是华硕 ROG Flow Z13 GZ302EA 的试验性驱动，已在 **Fedora 45 x86_64、内核 `7.3.11-300.fc45.x86_64`** 实测。Secure Boot 开启时，后摄成功读取了两次 1080p 视频流。预编译模块会在你的电脑上用本机密钥签名。驱动包含试验版 AMDGPU，请保留一个可以从 GRUB 启动的 Fedora 原版内核。

## Fedora 自动重编译

当前支持尝试构建 Fedora 标准 x86_64 7.3.x 内核。只有上面列出的版本通过实机验证。其他内核系列和发行版需要独立适配。每次构建都检查开发包对应的源码 RPM、签名、补丁、模块名和内核版本。请先安装依赖，在项目根目录启用当前用户的后台任务。

```bash
sudo dnf install kernel-devel-matched git gcc make binutils cpio rpm elfutils-libelf-devel openssl-devel xz zstd
./scripts/autobuild.sh enable
journalctl --user -u gz302-camera.service -n 30
```

登录期间，systemd 用户服务监听内核及开发包目录，登录后和每 30 分钟补查一次。缺少对应 kernel-devel 时等待，下载或编译失败时下次重试。拉取新版项目后重新执行 enable 刷新脚本和补丁。用 `./scripts/autobuild.sh disable` 停止任务。手动运行 `./scripts/rebuild.sh` 构建当前内核，也可依次传入完整内核版本和本地源码 RPM，方便使用已从镜像下架的旧版本。

自动任务只生成未签名模块。首次使用请按下方步骤安装工具、提取固件并登记 MOK。进入目标内核并确认它是默认启动项后，用以下命令检查并安装编译结果。安装会替换该内核使用的 AMDGPU，请保留可启动的原版内核。每个内核单独备份启动镜像。需要从其他内核恢复时，执行 `sudo ./scripts/camera-setup.sh uninstall 完整目标内核版本`。

```bash
modules="${XDG_CACHE_HOME:-$HOME/.cache}/asus-gz302-linux-camera/$(uname -r)"
./scripts/camera-setup.sh check "$modules" "$HOME/.cache/gz302-camera-firmware"
sudo ./scripts/camera-setup.sh install "$modules" "$HOME/.cache/gz302-camera-firmware"
```

## 安装 v0.1.0 预编译版

1. 用 `uname -r` 和 `cat /sys/class/dmi/id/board_name` 确认内核版本和机型。当前默认启动项也必须使用这个内核。
2. 安装工具：

   ```bash
   sudo dnf install curl 7zip python3-unicorn xz zstd openssl mokutil dracut grubby kernel-devel-7.3.11-300.fc45.x86_64
   ```

3. 从 [Release](https://github.com/yanghua-177/asus-gz302-linux-camera/releases/tag/v0.1.0) 下载预编译包和 `SHA256SUMS`。在下载目录里校验并解压：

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

如果试验驱动影响显示，在 GRUB 中选择保留的另一版 Fedora 原版内核，然后运行 `sudo ./scripts/camera-setup.sh uninstall` 并重启。安装脚本保留原启动镜像用于恢复，无需关闭 Secure Boot。Fedora 的内核更新可照常进行。

固件由脚本从 Microsoft Update Catalog 的官方驱动包下载、校验并在本机生成。仓库和 Release 不含固件或签名私钥。源码重建方式和许可见[英文说明](README.md)。
