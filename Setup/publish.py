"""Publish a signed EmoteSwap build and retire only superseded downloads."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
from release import openssl, pin

from publisher import installers
NAME = re.compile(r'EmoteSwap-([0-9]+\.[0-9]+(?:\.[0-9]+)?)-(Mac-(?:App|Setup)\.zip|Windows-(?:ARM64|x64)-Setup\.exe)')
FEED = 'latest.json'
GUIDE = 'README-Install.txt'


def version(tag):
    parts = tuple(map(int, tag.split('.')))
    return parts + (0,) * (3 - len(parts))


def verified(raw):
    envelope = json.loads(raw)
    body = base64.b64decode(envelope['body'], validate=True)
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp)
        (directory/'key').write_bytes(bytes.fromhex('302a300506032b6570032100') + base64.b64decode(pin))
        (directory/'sig').write_bytes(base64.b64decode(envelope['signature'], validate=True))
        (directory/'body').write_bytes(body)
        subprocess.run([openssl, 'pkeyutl', '-verify', '-rawin', '-pubin', '-keyform', 'DER',
                        '-inkey', 'key', '-sigfile', 'sig', '-in', 'body'], cwd=tmp, check=True)
    doc = json.loads(body)
    if doc['format'] != 'EmoteSwap/app/1' or not doc['files']:
        raise ValueError('Invalid release')
    for name in doc['files']:
        m = NAME.fullmatch(name)
        if not m or m[1] != doc['version']:
            raise ValueError(name)
    return doc


def obsolete(folder, names):
    current = {NAME.fullmatch(n)[2]: version(NAME.fullmatch(n)[1]) for n in names}
    for path in folder.iterdir():
        m = NAME.fullmatch(path.name)
        if m and m[2] in current and version(m[1]) < current[m[2]]:
            if not path.is_symlink() and path.is_file():
                yield path


def uploaded(path):
    return subprocess.check_output(['mdls', '-raw', '-name', 'kMDItemIsUploaded', str(path)]).strip() == b'1'


def publish(pack, dest, ready=uploaded):
    if dest.is_symlink() or not dest.is_dir() or pack.samefile(dest):
        raise ValueError('Use a separate, existing shared Installers directory.')
    raw = (pack/FEED).read_bytes()
    doc = verified(raw)
    previous = (dest/FEED).read_bytes()
    if previous != raw and version(verified(previous)['version']) >= version(doc['version']):
        raise ValueError('Refusing to overwrite a newer or different same-version release.')
    files = {n: (pack/n).read_bytes() for n in doc['files']}
    for name, data in files.items():
        if hashlib.sha256(data).hexdigest() != doc['files'][name]:
            raise ValueError(name)
    files[GUIDE] = (pack/GUIDE).read_bytes()
    files[FEED] = raw
    for name, data in files.items():
        target = dest/name
        if target.is_symlink() or (name in doc['files'] and target.exists() and target.read_bytes() != data):
            raise ValueError('Conflicting download: ' + name)
        if target.exists() and target.read_bytes() == data:
            continue
        if (dest/FEED).read_bytes() != previous:
            raise RuntimeError('Release changed during publishing')
        with tempfile.NamedTemporaryFile(dir=dest, delete=False, suffix='.tmp') as stage:
            stage.write(data)
        os.replace(stage.name, target)
    for _ in range(61):
        if all(ready(dest/n) for n in files):
            break
        time.sleep(2)
    else:
        raise RuntimeError('Sync pending. Older downloads kept. Rerun after sync.')
    if any((dest/n).read_bytes() != data for n, data in files.items()):
        raise RuntimeError('Release changed. Cleanup cancelled.')
    for old in list(obsolete(dest, doc['files'])):
        if (dest/FEED).read_bytes() != raw:
            raise RuntimeError('Release changed. Cleanup cancelled.')
        old.unlink()
        print('Removed', old.name)
    print('Published and verified', doc['version'])


if __name__ == '__main__':
    publish(Path(sys.argv[1]).resolve()/'Installers', installers())
