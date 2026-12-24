"""Build both desktop test packages with Godot 4.7.2 and standard Python 3."""
import io
import os
import plistlib
import re
import struct
import subprocess
import sys
import tarfile
import tempfile
import time
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CONFIG = (ROOT / 'project.godot').read_text(encoding='utf8')
APP = re.search(r'^config/name="([^"]+)"', CONFIG, re.M)[1]
VERSION = re.search(r'^config/version="([^"]+)"', CONFIG, re.M)[1]
DEST = ROOT / 'build' / 'desktop'


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def readme(system):
    """README.txt for one package: tools/release/README-<system>.txt with the version filled in."""
    text = (ROOT / 'tools' / 'release' / ('README-' + system + '.txt')).read_text(encoding='utf8')
    text = text.replace('\r\n', '\n').replace('{version}', VERSION)
    require('{' not in text and VERSION in text, 'README template for ' + system)
    return text.replace('\n', '\r\n' if system == 'Windows' else '\n').encode('utf8')


def check_mac(z):
    prefix = APP + '.app/Contents/'
    info = plistlib.loads(z.read(prefix + 'Info.plist'))
    require(info['CFBundleShortVersionString'] == VERSION, 'version mismatch')
    require(info['CFBundleIdentifier'] == 'studio.isaacflores.' + APP.lower(), 'app ID')
    require(info['CFBundleExecutable'] == APP, 'executable name')
    require(b'Open Anyway' in z.read('README.txt') and z.read('LICENSE.txt'), 'missing README or licence')
    require(z.read(prefix + 'Resources/' + APP + '.pck').startswith(b'GDPC'), 'missing pack')
    require(z.read(prefix + 'Resources/icon.icns').startswith(b'icns'), 'missing icon')
    require(z.read(prefix + '_CodeSignature/CodeResources'), 'missing resource seal')
    exe = prefix + 'MacOS/' + APP
    require(z.getinfo(exe).external_attr >> 16 & 0o111, 'not executable')
    data = z.read(exe)
    require(data[:8] == bytes.fromhex('cafebabe00000002'), 'expected Universal 2')
    cpus = set()
    for j in range(2):
        cpu, _, start, length, _ = struct.unpack_from('>5I', data, 8 + 20*j)
        cpus.add(cpu)
        require(start + length <= len(data), 'truncated slice')
        ncmds = struct.unpack_from('<I', data, start + 16)[0]
        pos = start + 32
        for _ in range(ncmds):
            cmd, size = struct.unpack_from('<II', data, pos)
            if cmd == 0x1d:
                off, size_sig = struct.unpack_from('<II', data, pos + 8)
                require(size_sig and off + size_sig <= length, 'invalid signature bounds')
                require(data[start+off:start+off+4] == bytes.fromhex('fade0cc0'), 'missing signature')
                break
            pos += size
        else:
            raise ValueError('unsigned slice')
    require(cpus == {0x01000007, 0x0100000c}, 'expected arm64 and x86_64')


def package(raw):
    DEST.mkdir(parents=True, exist_ok=True)
    base = APP + '-' + VERSION
    docs = ['LICENSE.txt', 'THIRD_PARTY_NOTICES.txt']
    mac = DEST / (base + '-macOS-universal-adhoc.zip')
    linux = DEST / (base + '-Linux-x86_64.tar.gz')
    with zipfile.ZipFile(raw / (APP + '.zip')) as src, zipfile.ZipFile(mac, 'w') as dst:
        for item in src.infolist():
            data = src.read(item)
            dst.writestr(item, data)
        for doc in docs:
            dst.write(ROOT / doc, doc)
        item = zipfile.ZipInfo('README.txt', time.localtime()[:6])
        item.external_attr = 0o644 << 16
        dst.writestr(item, readme('macOS'))
    with zipfile.ZipFile(mac) as z:
        require(z.testzip() is None, 'ZIP checksum failure')
        check_mac(z)
    with tarfile.open(linux, 'w:gz', compresslevel=6) as tar:
        files = [(name, ((raw if name == APP else ROOT) / name).read_bytes()) for name in [APP] + docs]
        for name, data in files + [('README.txt', readme('Linux'))]:
            item = tarfile.TarInfo(APP + '/' + name)
            item.mode = 0o755 if name == APP else 0o644
            item.size = len(data)
            tar.addfile(item, io.BytesIO(data))
    with tarfile.open(linux) as tar:
        item = tar.getmember(APP + '/' + APP)
        data = tar.extractfile(item).read()
        require(item.mode == 0o755, 'Linux permissions')
        require(VERSION.encode() in tar.extractfile(APP + '/README.txt').read(), 'missing README')
        require(data.startswith(b'\x7fELF\x02\x01') and data[18:20] == b'\x3e\x00', 'expected Linux x86_64')
        require(data[-4:] == b'GDPC', 'missing embedded pack')
        offset = len(data)-12-struct.unpack_from('<Q', data, len(data)-12)[0]
        require(data[offset:offset+4] == b'GDPC', 'invalid pack offset')
    print(mac, linux, sep='\n')


if __name__ == '__main__':
    godot = os.environ.get('GODOT', 'godot')
    def run(*args):
        subprocess.run([godot, '--headless', '--path', str(ROOT), *args], check=True)
    if sys.argv[1:] == ['--package-only']:
        package(Path.cwd())
    else:
        run('--import')
        with tempfile.TemporaryDirectory() as tmp:
            raw = Path(tmp)
            run('--export-release', 'Linux', str(raw / APP))
            run('--export-release', 'macOS', str(raw / (APP + '.zip')))
            package(raw)
