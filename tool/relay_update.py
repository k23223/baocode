"""Sign an approved Relay release offline, then verify and activate it on the mirror."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

PUBLIC = 'MCowBQYDK2VwAyEAPHLj/bbhUJhSBy3FSnJj5n8uMN7ZFmNB8Gg36uiKrd0='
ORIGIN = 'https://dl.mxouai.com/relay'
MANIFEST = 'desktop-manifest.json'
ALIASES = {
    'macos-arm64.dmg': 'arm64.dmg', 'macos-x64.dmg': 'x64.dmg',
    'windows-x64.exe': 'setup.exe', 'windows-arm64.exe': 'setup-arm64.exe',
    'linux-x64.deb': 'linux-amd64.deb', 'linux-arm64.deb': 'linux-arm64.deb',
}
FILES = [*ALIASES, 'macos-arm64.zip', 'macos-x64.zip']


def require(ok, message):
    if not ok:
        raise ValueError(message)


def ed25519(message, *, key=None, signature=None):
    with tempfile.TemporaryDirectory() as tmp:
        data = Path(tmp) / 'payload'
        data.write_bytes(message.encode())
        args = ['openssl', 'pkeyutl', '-rawin', '-in', data]
        if key:
            raw = subprocess.check_output(args + ['-sign', '-inkey', key])
            return base64.b64encode(raw).decode()
        pub, sig = Path(tmp) / 'public', Path(tmp) / 'signature'
        pub.write_bytes(base64.b64decode(PUBLIC))
        sig.write_bytes(base64.b64decode(signature, validate=True))
        subprocess.run(args + ['-verify', '-pubin', '-keyform', 'DER', '-inkey', pub,
                               '-sigfile', sig], check=True, stdout=subprocess.DEVNULL)


def digest(path):
    require(path.is_file() and not path.is_symlink() and path.stat().st_size, path)
    sha = hashlib.sha256()
    with path.open('rb') as src:
        for block in iter(lambda: src.read(1024 * 1024), b''):
            sha.update(block)
    return sha.hexdigest()


def version_tuple(version):
    require(re.fullmatch(r'\d+\.\d+\.\d+\+[1-9]\d*', version), 'Expected stable x.y.z+build')
    return tuple(map(int, re.split(r'[.+]', version)))


def describe(folder, version, key=None, signed=None):
    marketing = version.split('+')[0]
    platforms, manual = {}, {}
    for name in FILES:
        path = folder / f'MxouaiRelay-{marketing}-{name}'
        sha = digest(path)
        if name.endswith('.dmg'):
            manual[name] = sha
            continue
        platform = name.split('.')[0]
        size = path.stat().st_size
        payload = f'baocode-update-v1\n{version}\n{platform}\n{size}\n{sha}\n'
        if key:
            signature = ed25519(payload, key=key)
        else:
            signature = signed['platforms'][platform]['signature']
            ed25519(payload, signature=signature)
        platforms[platform] = dict(url=f'{ORIGIN}/{version}/{name}', size=size,
                                   sha256=sha, signature=signature)
    return dict(platforms=platforms, manual=manual)


def sign(folder, version, date, key, bootstrap):
    version_tuple(version)
    if bootstrap:
        require(version == '2.0.14+47', 'Bootstrap is only for the original manual release')
        files = dict(platforms={})
    else:
        require(version_tuple(version) > version_tuple('2.0.14+47'), 'Old release')
        require((folder / 'relay-version.txt').read_text().strip() == version, 'Build mismatch')
        files = describe(folder, version, key=key)
    body = json.dumps(dict(version=version, pubDate=date, **files), separators=(',', ':'))
    payload = 'mxouai-relay-v1\n' + body
    signature = ed25519(payload, key=key)
    ed25519(payload, signature=signature)
    with (folder / MANIFEST).open('x') as output:
        json.dump(dict(version=version, pubDate=date, signed=body, signature=signature), output)


def verified(path):
    envelope = json.loads(path.read_text())
    ed25519('mxouai-relay-v1\n' + envelope['signed'], signature=envelope['signature'])
    body = json.loads(envelope['signed'])
    for field in ('version', 'pubDate'):
        require(body[field] == envelope[field], field)
    version_tuple(body['version'])
    return body


def activate(folder, root):
    public = root / 'public'
    require(public.is_symlink() and public.resolve().parent == root.resolve(), 'Unexpected public link')
    current = public / MANIFEST
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        stage = Path(tmp)
        latest = stage / 'latest'
        latest.mkdir(mode=0o755)
        shutil.copyfile(folder / MANIFEST, latest / MANIFEST)
        body = verified(latest / MANIFEST)
        version = body['version']
        if current.exists():
            require(version_tuple(version) > version_tuple(verified(current)['version']), 'Not newer')
        if version == '2.0.14+47' and body['platforms'] == {}:
            for suffix in ALIASES.values():
                name = 'MxouaiRelay-latest-' + suffix
                os.link(public / name, latest / name)
        else:
            require(version_tuple(version) > version_tuple('2.0.14+47'), 'Old release')
            prefix = 'MxouaiRelay-' + version.split('+')[0] + '-'
            assets = stage / 'assets'
            assets.mkdir(mode=0o755)
            for name in FILES:
                src = folder / (prefix + name)
                require(src.is_file() and not src.is_symlink(), name)
                shutil.copyfile(src, stage / (prefix + name))
            for field, value in describe(stage, version, signed=body).items():
                require(value == body[field], field)
            for name in FILES:
                path = stage / (prefix + name)
                path.chmod(0o644)
                if name in ALIASES:
                    os.link(path, latest / ('MxouaiRelay-latest-' + ALIASES[name]))
                path.rename(assets / name)
            versions = root / 'relay'
            versions.mkdir(exist_ok=True, mode=0o755)
            versions.chmod(0o755)
            assets.chmod(0o755)
            assets.rename(versions / version)
        latest.chmod(0o755)
        (latest / MANIFEST).chmod(0o644)
        target = root / ('.relay-' + version)
        latest.rename(target)
        link = stage / 'public'
        link.symlink_to(target.name)
        link.replace(public)
        print('Activated', version, 'platforms:', len(body['platforms']))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    signer = commands.add_parser('sign')
    signer.add_argument('folder', type=Path)
    signer.add_argument('version')
    signer.add_argument('date')
    signer.add_argument('--key', type=Path, required=True)
    signer.add_argument('--bootstrap', action='store_true')
    sync = commands.add_parser('activate')
    sync.add_argument('folder', type=Path)
    sync.add_argument('root', type=Path)
    args = parser.parse_args()
    if args.command == 'sign':
        sign(args.folder, args.version, args.date, args.key, args.bootstrap)
    else:
        activate(args.folder, args.root)
