# Source provenance

- Original Linux changes and firmware generators: Seifelden Abdelmonem (Terminus-star), [asus-gz302-ov13b10-isp4](https://github.com/Terminus-star/asus-gz302-ov13b10-isp4) at commit `0762a82278b5e0f1a02a26e03685d99b98247cef`. This port uses its 0002, 0004, 0006, 0007 and 0008 changes, adapted over Linux 7.3.11. The port preserves upstream copyright notices and the Fedora kernel's buffer-list locking.
- The amdgpu ACPI match was informed by [the OMNI13B1 RFC](https://kernelthread.org/t/20261103155313.114347-1-saif.elden.hatim@gmail.com). The board-specific firmware filename and module-loading configuration are part of this port.
- The revised Windows routine offsets and known-good firmware combination were published by [antitux in upstream issue #3](https://github.com/Terminus-star/asus-gz302-ov13b10-isp4/issues/3). The updated generators are keyed to the verified catalog package or its checked function fingerprint.
- Base kernel sources and build ABI: Fedora kernel `7.3.11-300.fc45`. The unmodified Fedora source RPM is provided separately in the matching Release.
- Proprietary firmware and Windows driver files remain the property of their owners. The scripts obtain input files from the official Microsoft Update Catalog on the user's machine. They are not redistributed here.
