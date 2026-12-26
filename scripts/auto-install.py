#!/usr/bin/python3 -I
# SPDX-License-Identifier: GPL-2.0-only
"""Fedora BLS one-shot camera trial and promotion. Run from a root-owned snapshot."""
import fcntl
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time

REPO = Path(__file__).resolve().parents[1]
STATE = Path('/var/lib/gz302-camera-auto')
PENDING = STATE / 'pending'
BOOT = Path('/boot')
ENTRIES = BOOT / 'loader/entries'
FIRMWARE = Path('/usr/lib/firmware/amdgpu')
MODULES = ('amdgpu', 'amd_isp4', 'amd_isp4_capture', 'ov13b10')
BOOT_ID = Path('/proc/sys/kernel/random/boot_id').read_text().strip()


def run(*args, **kwargs):
    subprocess.run(args, check=True, **kwargs)


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def supported(kernel):
    return subprocess.run(['bash', '-c', 'source "$1"; kernel_profile "$2"',
                           'profile', REPO / 'scripts/kernel-profile.sh', kernel],
                          env=dict(os.environ, repo=str(REPO))).returncode == 0


def default_kernel():
    return Path(output('grubby', '--default-kernel')).name.removeprefix('vmlinuz-')


def next_entry():
    for line in output('grub2-editenv', '-', 'list').splitlines():
        if line.startswith('next_entry='):
            return line.partition('=')[2]
    return ''


def signing_dir():
    for directory in (Path('/var/lib/gz302-fedora-camera'), Path('/var/lib/gz302-camera-test')):
        key = directory / 'module.key'
        cert = directory / 'module.der'
        if not key.is_file() or not cert.is_file():
            continue
        require(key.stat().st_uid == 0 and not key.stat().st_mode & 0o077, 'Unsafe key permissions')
        with tempfile.TemporaryDirectory() as tmp:
            run('mokutil', '--export', cwd=tmp)
            if not any(item.read_bytes() == cert.read_bytes() for item in Path(tmp).glob('*.der')):
                continue
        run('openssl', 'x509', '-inform', 'DER', '-in', cert, '-noout', '-checkend', '0')
        require(output('openssl', 'pkey', '-in', key, '-pubout') ==
                output('openssl', 'x509', '-inform', 'DER', '-in', cert, '-noout', '-pubkey'),
                'Certificate and local key do not match')
        return directory
    raise RuntimeError('Enroll the camera signing certificate first')


def preflight():
    require(Path('/sys/class/dmi/id/board_name').read_text().strip() == 'GZ302EA', 'Wrong board')
    run('sha256sum', '-c', REPO / 'scripts/firmware.sha256', cwd=FIRMWARE)
    signing_dir()


def trial_entry(text, kernel, token):
    image = f'initramfs-{kernel}.img'
    lines = text.splitlines()
    for field in ('initrd', 'options', 'linux', 'title'):
        require(sum(line.split()[:1] == [field] for line in lines) == 1, f'Unexpected BLS {field}')
    for index, line in enumerate(lines):
        field = line.split()[:1]
        if field == ['initrd']:
            require('/' + image in line, 'Missing standard Fedora image')
            lines[index] = line.replace(image, f'gz302-{kernel}.img')
        elif field == ['linux']:
            require(line.split()[1] == f'/vmlinuz-{kernel}', 'Wrong BLS kernel')
        elif field == ['options']:
            lines[index] += f' gz302.trial={token}'
        elif field == ['title']:
            lines[index] = f'title Fedora Linux ({kernel}, camera trial)'
    return '\n'.join(lines) + '\n'


def atomic_copy(source, target):
    temporary = target.with_suffix('.gz302-partial')
    try:
        shutil.copyfile(source, temporary)
        temporary.chmod(0o600)
        run('restorecon', temporary)
        temporary.replace(target)
    finally:
        temporary.unlink(missing_ok=True)


def build_image(kernel, work, unsigned):
    keydir = signing_dir()
    root = work / 'lib/modules'
    root.mkdir(parents=True)
    tree = root / kernel
    run('cp', '-a', '--reflink=auto', Path('/usr/lib/modules') / kernel, root)
    updates = tree / 'updates/gz302-fedora-camera'
    updates.mkdir(parents=True)
    for name in MODULES:
        module = updates / (name + '.ko')
        shutil.copyfile(unsigned / module.name, module)
        run(f'/usr/src/kernels/{kernel}/scripts/sign-file', 'sha512', keydir / 'module.key',
            keydir / 'module.der', module)
        require(output('modinfo', '-F', 'signer', module), 'Missing module signature')
    run('depmod', '-b', work, kernel)
    conf = work / 'modprobe.conf'
    conf.write_text('softdep amdgpu pre: amd_isp4\n')
    image = work / 'trial.img'
    run('dracut', '--kmoddir', tree, '--no-hostonly-cmdline', '--force-drivers',
        'amd_isp4 ov13b10 amdgpu amd_isp4_capture', '--include', conf,
        '/etc/modprobe.d/gz302-fedora-camera.conf', '--install', FIRMWARE / 'gz302-isp_4_1_1.bin',
        image, kernel)
    contents = output('lsinitrd', image).splitlines()
    for name in MODULES:
        module = updates / (name + '.ko')
        paths = [line.split()[-1] for line in contents if line.endswith('/updates/gz302-fedora-camera/' + module.name)]
        require(len(paths) == 1, f'Missing {name} in trial image')
        require(subprocess.check_output(['lsinitrd', '-f', paths[0], image]) == module.read_bytes(),
                f'Unexpected {name} in trial image')
    return image


def cleanup(kernel):
    entry = f'gz302-{kernel}-trial'
    if next_entry() == entry:
        run('grub2-editenv', '-', 'unset', 'next_entry')
    (ENTRIES / (entry + '.conf')).unlink(missing_ok=True)
    (BOOT / f'gz302-{kernel}.img').unlink(missing_ok=True)
    shutil.rmtree(STATE / 'modules', ignore_errors=True)
    PENDING.unlink(missing_ok=True)


def prepare(kernel):
    require((BOOT / f'initramfs-{kernel}.img').is_file(), 'Missing stock image')
    entries = list(ENTRIES.glob(f'*-{kernel}.conf'))
    require(len(entries) == 1, 'Expected one Fedora BLS entry')
    entry = f'gz302-{kernel}-trial'
    trial = ENTRIES / (entry + '.conf')
    image = BOOT / f'gz302-{kernel}.img'
    require(not trial.exists() and not image.exists(), 'Existing trial files')
    preflight()
    with tempfile.TemporaryDirectory(dir=STATE) as tmp:
        work = Path(tmp)
        config = work / 'entry'
        config.write_text(trial_entry(entries[0].read_text(), kernel, BOOT_ID))
        unsigned = work / 'unsigned'
        run(REPO / 'scripts/build-modules.sh', unsigned,
            env=dict(os.environ, KERNEL_RELEASE=kernel, TMPDIR=str(work)))
        candidate = build_image(kernel, work, unsigned)
        require(default_kernel() == kernel and not next_entry(), 'Boot selection changed')
        marker = STATE / 'pending.new'
        marker.write_text(f'{kernel} {BOOT_ID}\n')
        marker.replace(PENDING)
        try:
            unsigned.rename(STATE / 'modules')
            atomic_copy(candidate, image)
            atomic_copy(config, trial)
            require(default_kernel() == kernel and not next_entry(), 'Unexpected boot selection')
            run('grub2-reboot', entry)
            require(next_entry() == entry, 'Failed to schedule trial')
        except BaseException:
            cleanup(kernel)
            raise
    print('One-shot camera trial ready for the next reboot', kernel)


def healthy():
    live = all((Path('/sys/module') / name / 'initstate').is_file() and
               (Path('/sys/module') / name / 'initstate').read_text().strip() == 'live' for name in MODULES)
    camera = any('amd_isp_capture' in str(node.resolve()) and (node / 'name').read_text().strip() == 'Preview'
                 for node in Path('/sys/class/video4linux').glob('video*'))
    return live and camera and subprocess.run(['systemctl', 'is-active', '--quiet', 'display-manager']).returncode == 0


def verify_loaded(directory):
    with tempfile.TemporaryDirectory() as tmp:
        note = Path(tmp) / 'build-id'
        for name in MODULES:
            run('objcopy', '--dump-section', f'.note.gnu.build-id={note}',
                directory / (name + '.ko'), Path(tmp) / 'copy')
            loaded = Path('/sys/module') / name / 'notes/.note.gnu.build-id'
            require(note.read_bytes() == loaded.read_bytes(), f'Unexpected loaded module {name}')
            note.unlink()


def finish(kernel, token):
    if token == BOOT_ID:
        if next_entry() != f'gz302-{kernel}-trial':
            cleanup(kernel)
        return
    failed = STATE / ('failed-' + kernel)
    failed.touch()
    try:
        require(os.uname().release == kernel and f'gz302.trial={token}' in Path('/proc/cmdline').read_text().split(),
                'Trial skipped or failed to boot. Keeping Fedora boot image')
        for attempt in range(30):
            if healthy():
                break
            time.sleep(3)
        else:
            raise RuntimeError('Trial failed device checks. Reboot for stock drivers')
        verify_loaded(STATE / 'modules')
        run(REPO / 'scripts/camera-setup.sh', 'install', STATE / 'modules', FIRMWARE,
            env=dict(os.environ, GZ302_TRIAL=str(BOOT / f'gz302-{kernel}.img'),
                     GZ302_KEYDIR=str(signing_dir())))
        failed.unlink()
    finally:
        cleanup(kernel)


def main():
    require(os.geteuid() == 0, 'Requires root')
    os.umask(0o077)
    STATE.mkdir(mode=0o700, exist_ok=True)
    with (STATE / 'lock').open('w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if sys.argv[1:] == ['check']:
            preflight()
            require(healthy(), 'Current camera or display is unavailable')
            verify_loaded(Path(output('modinfo', '-F', 'filename', 'amdgpu')).parent)
            return
        if sys.argv[1:] not in ([], ['cancel']):
            raise RuntimeError('Unknown command')
        if PENDING.exists():
            kernel, token = PENDING.read_text().split()
            require(supported(kernel), 'Unknown pending kernel')
            if sys.argv[1:] == ['cancel']:
                cleanup(kernel)
            else:
                finish(kernel, token)
            return
        if sys.argv[1:] == ['cancel']:
            return
        kernel = default_kernel()
        if not supported(kernel) or (STATE / ('failed-' + kernel)).exists():
            return
        if next_entry():
            return
        for name in MODULES:
            if '/kernel/' not in output('modinfo', '-k', kernel, '-F', 'filename', name):
                return
        if not Path(f'/usr/src/kernels/{kernel}/Module.symvers').exists():
            run('dnf', '--repo=fedora', '--repo=updates', '--setopt=install_weak_deps=False',
                '--setopt=installonly_limit=0', '-y', 'install', f'kernel-devel-{kernel}')
        prepare(kernel)


if __name__ == '__main__':
    main()
