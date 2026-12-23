"""Relay build-only handoff. Run with python3 -I; see docs/relay-release.md."""

import argparse
import base64
import gzip
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from urllib.parse import urlsplit
import zipfile

CONFIG = Path('.github/relay-build.json')
WORKFLOW = '.github/workflows/relay-build-only.yml'
DELIVER = 'Deliver encrypted download link to the distribution host'
DARWIN = ('darwin-x64', 'darwin-arm64')
# Same digest order as tool/build_remote_server.dart.
PLATFORMS = ('linux-x64', 'linux-arm64', 'linux-riscv64', *DARWIN, 'windows-x64', 'windows-arm64')
INSTALLERS = {'setup.exe': 'windows-x64.exe', 'setup-arm64.exe': 'windows-arm64.exe',
              'linux-amd64.deb': 'linux-x64.deb', 'linux-arm64.deb': 'linux-arm64.deb'}
BACKOFF = (0, 5, 15, 30)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def file_sha(path, *, compressed=False):
    # Bound expansion of each nested gzip as well as the outer ZIP.
    digest = hashlib.sha256()
    total = 0
    with (gzip.open if compressed else open)(path, 'rb') as stream:
        while chunk := stream.read(1024 * 1024):
            total += len(chunk)
            require(not compressed or total <= 256_000_000, 'Oversized server binary')
            digest.update(chunk)
    require(total, 'Empty file')
    return digest.hexdigest()


def server_metadata(path):
    return [file_sha(path, compressed=True), path.stat().st_size, file_sha(path)]


def check_version(version):
    require(re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+\+[1-9][0-9]*', version), 'Invalid Relay version')


def gpg(home, *args, data=b''):
    return subprocess.run(['gpg', '--homedir', home, '--batch', '--quiet', *args],
                          input=data, capture_output=True, check=True).stdout


def prepare(version, mac, home):
    """On the distribution host only. Export public material, never copy a supplied key file."""
    check_version(version)
    native = {p: server_metadata(mac / f'baocode-server-{p}.gz') for p in DARWIN}
    home.mkdir(mode=0o700)
    gpg(home, '--pinentry-mode', 'loopback', '--passphrase', '', '--quick-generate-key',
        'Relay delivery', 'rsa3072', 'encr', '2d')
    keys = gpg(home, '--with-colons', '--list-keys').decode().splitlines()
    fingerprint, = [line.split(':')[9] for line in keys if line.startswith('fpr:')]
    public = gpg(home, '--export', fingerprint)
    require(public, 'No delivery public key')
    return dict(version=version, native=native, fingerprint=fingerprint,
                public=base64.b64encode(public).decode())


def encrypt(config, data):
    fingerprint = config['fingerprint']
    require(re.fullmatch('[A-F0-9]{40}', fingerprint), 'Invalid delivery fingerprint')
    with tempfile.TemporaryDirectory() as home:
        gpg(home, '--import', data=base64.b64decode(config['public'], validate=True))
        return gpg(home, '--trust-model', 'always', '--recipient', fingerprint, '--encrypt', data=data)


def manifest(config, root):
    digests = hashlib.sha256()
    files = {}
    require(set(config['native']) == set(DARWIN), 'Missing macOS metadata')
    for platform in PLATFORMS:
        if platform in DARWIN:
            raw, size, digest = config['native'][platform]
        else:
            raw, size, digest = server_metadata(root / f'baocode-server-{platform}.gz')
        require(size > 0 and all(re.fullmatch('[a-f0-9]{64}', h) for h in (raw, digest)),
                'Invalid server metadata')
        digests.update(bytes.fromhex(raw))
        files[platform] = dict(size=size, sha256=digest)
    version = config['version'].replace('+', '.') + '-' + digests.hexdigest()[:12]
    for platform, entry in files.items():
        entry['url'] = f'https://dl.mxouai.com/servers/{version}/baocode-server-{platform}.gz'
    return dict(version=version, files=files)


def contents(version):
    base = 'MxouaiRelay-' + version.split('+')[0] + '-'
    names = {'VERSION', 'relay-version.txt', base + 'servers.json'}
    names.update(base + suffix for suffix in INSTALLERS.values())
    names.update(f'baocode-server-{p}.gz' for p in PLATFORMS if p not in DARWIN)
    return names, base + 'SHA256SUMS.txt'


def checksums(root, names):
    return ''.join(f'{file_sha(root / name)}  {name}\n' for name in sorted(names))


def verify_files(config, root):
    version = config['version']
    names, table = contents(version)
    require((root / table).read_bytes() == checksums(root, names).encode(), 'Checksum mismatch')
    require((root / 'relay-version.txt').read_text().strip() == version, 'Incorrect app version')
    expected = manifest(config, root)
    require((root / 'VERSION').read_text().strip() == expected['version'], 'Incorrect server version')
    path = root / f"MxouaiRelay-{version.split('+')[0]}-servers.json"
    require(json.loads(path.read_bytes()) == expected, 'Server manifest mismatch')


def collect(config, dist, remote):
    version = config['version']
    marketing = version.split('+')[0]
    source, base = '1元中转-' + marketing + '-', 'MxouaiRelay-' + marketing + '-'
    require({p.name for p in dist.iterdir()} == {source + s for s in INSTALLERS},
            'Expected exactly four original installers')
    for src, dest in INSTALLERS.items():
        path = dist / (source + src)
        require(path.is_file() and path.stat().st_size, 'Empty installer')
        path.rename(dist / (base + dest))
    (dist / 'relay-version.txt').write_text(version + '\n')
    shutil.copyfile(remote / 'servers.json', dist / (base + 'servers.json'))
    names, table = contents(version)
    for name in names:
        if name == 'VERSION' or name.endswith('.gz'):
            shutil.copyfile(remote / name, dist / name)
    (dist / table).write_text(checksums(dist, names))
    verify_files(config, dist)


def request(repo, path, token=None, redirect=False):
    # Never follow a Location with the runner's Authorization header. Do not log
    # the body, headers or exception details (any of them could include a URL).
    headers = {'User-Agent': 'release-client', 'Accept': 'application/vnd.github+json'}
    if token:
        headers['Authorization'] = 'Bearer ' + token
    for delay in BACKOFF:
        time.sleep(delay)
        conn = http.client.HTTPSConnection('api.github.com', timeout=15)
        try:
            conn.request('GET', f'/repos/{repo}/{path}', headers=headers)
            response = conn.getresponse()
            status = response.status
            print('Delivery' if redirect else 'Metadata', 'HTTP', status, file=sys.stderr, flush=True)
            if redirect and status == 302:
                return checked_url(response.getheader('Location'))
            if not redirect and status == 200:
                return json.loads(response.read())
            if status not in (404, 408, 429, 500, 502, 503, 504):
                break
        except (http.client.HTTPException, OSError):
            print('GitHub connection failed', file=sys.stderr, flush=True)
        finally:
            conn.close()
    raise RuntimeError('GitHub request failed; check status and retry the failed job')


def checked_url(url):
    require(url and re.fullmatch(r'https://[a-zA-Z0-9.-]+/[^\s"\\#]+', url), 'Invalid download link')
    require(urlsplit(url).hostname.endswith(('.blob.core.windows.net', '.actions.githubusercontent.com',
                                             '.githubusercontent.com')), 'Unexpected artifact host')
    return url


def bundle(repo, run, commit, branch, token=None, expected='', optional=False):
    name = 'relay-bundle-' + run
    # Look up the exact name even when rerunning only deliver without job outputs.
    for delay in BACKOFF:
        time.sleep(delay)
        info = request(repo, f'actions/runs/{run}/artifacts?per_page=100', token)
        require(info['total_count'] == len(info['artifacts']), 'Incomplete artifact list')
        matches = [item for item in info['artifacts'] if item['name'] == name]
        if matches or optional:
            break
    if not matches and optional:
        return None
    require(len(matches) == 1, 'Missing or ambiguous bundle')
    item = matches[0]
    origin = item['workflow_run']
    require(str(origin['id']) == run and origin['head_sha'] == commit and origin['head_branch'] == branch
            and item['expired'] is False and re.fullmatch('[1-9][0-9]*', str(item['id']))
            and (not expected or str(item['id']) == expected) and 0 < item['size_in_bytes'] < 900_000_000
            and re.fullmatch('sha256:[a-f0-9]{64}', item['digest'] or ''), 'Unexpected bundle metadata')
    return item


def runner(config, prior):
    env = os.environ
    repo, token, run = env['GITHUB_REPOSITORY'], env['GH_TOKEN'], env['GITHUB_RUN_ID']
    item = bundle(repo, run, env['GITHUB_SHA'], env['GITHUB_REF_NAME'], token,
                  env.get('ARTIFACT_ID', ''), optional=prior)
    if prior:
        with open(env['GITHUB_OUTPUT'], 'a') as output:
            print('id=' + (str(item['id']) if item else ''), file=output)
        return
    aid = item['id']
    url = request(repo, f'actions/artifacts/{aid}/zip', token, redirect=True)
    encrypted = encrypt(config, url.encode())
    print(f'::notice title=Delivery::relay-v1:{aid}:' + base64.b64encode(encrypted).decode())


def extract(config, archive, dest):
    names, table = contents(config['version'])
    with zipfile.ZipFile(archive) as z:
        entries = z.infolist()
        require(set(z.namelist()) == names | {table} and len(entries) == len(names) + 1
                and sum(i.file_size for i in entries) < 1_000_000_000
                and all(i.file_size and stat.S_IFMT(i.external_attr >> 16) in (0, stat.S_IFREG)
                        and i.orig_filename == i.filename for i in entries), 'Unexpected ZIP contents')
        dest.mkdir(mode=0o700)
        for name in names | {table}:
            with z.open(name) as src, (dest / name).open('xb') as dst:
                shutil.copyfileobj(src, dst)
    verify_files(config, dest)


def delivery_job(jobs, run, commit):
    require(jobs and all(str(j['run_id']) == run and j['head_sha'] == commit
                         and j['conclusion'] == 'success' for j in jobs), 'Unsuccessful CI jobs')
    launched = {j['name'] for j in jobs if any(s['name'] == 'Install and launch the packaged app'
                                              and s['conclusion'] == 'success' for s in j['steps'])}
    require(launched == {f'Build {os_name} installer ({arch})' for os_name in ('Windows', 'Linux')
                         for arch in ('x64', 'arm64')}, 'Missing native launch checks')
    require(any(j['name'] == 'Verify and collect Windows, Linux and server artifacts' for j in jobs),
            'Missing collection job')
    job, = [j for j in jobs if j['name'] == DELIVER]
    return job


def receive(args):
    repo, run, commit, branch = args.repo, args.run, args.commit, args.branch
    config = json.loads(args.config.read_bytes())
    check_version(config['version'])
    require(re.fullmatch('[0-9a-f]{40}', commit) and re.fullmatch('[1-9][0-9]*', run), 'Invalid run identity')
    require(re.fullmatch(re.escape('ci/relay-build-' + config['version'].replace('+', '-')) + r'(-[\w.-]+)?',
                         branch), 'Unexpected version branch')
    path = 'actions/runs/' + run
    for _ in range(30):
        info = request(repo, path)
        require(info['head_sha'] == commit and info['head_branch'] == branch and info['path'] == WORKFLOW
                and str(info['id']) == run and info['event'] == 'push', 'Wrong workflow run')
        if info['status'] == 'completed':
            break
        time.sleep(10)
    require(info['conclusion'] == 'success', 'Run not successful; wait or retry failed jobs')
    latest = request(repo, path + '/jobs?filter=latest&per_page=100')
    jobs = latest['jobs']
    require(len(jobs) == latest['total_count'], 'Incomplete job list')
    job = delivery_job(jobs, run, commit)
    require(job['run_attempt'] == info['run_attempt'], 'Stale delivery attempt')
    notices = request(repo, f"check-runs/{job['id']}/annotations?per_page=100")
    messages = [a['message'].strip() for a in notices if a['message'].strip().startswith('relay-v1:')]
    require(len(messages) == 1 and re.fullmatch(r'relay-v1:[1-9][0-9]*:[A-Za-z0-9+/]+=*', messages[0]),
            'Missing or ambiguous delivery notice')
    _, aid, encrypted = messages[0].split(':', 2)
    item = bundle(repo, run, commit, branch, expected=aid)
    url = checked_url(gpg(args.home, '--decrypt', data=base64.b64decode(encrypted, validate=True)).decode())
    out = args.output
    out.mkdir(mode=0o700)
    (out / 'archive').mkdir()
    archive = out / 'archive/ci.zip'
    subprocess.run(['curl', '-qfs', '--proto', '=https', '--max-time', '360', '--max-filesize',
                    str(item['size_in_bytes']), '-o', archive, '--config', '-'],
                   input=f'url = "{url}"\n'.encode(), check=True, capture_output=True)
    require(archive.stat().st_size == item['size_in_bytes'] and
            'sha256:' + file_sha(archive) == item['digest'], 'Invalid archive size or digest')
    extract(config, archive, out / 'github')
    (out / 'jobs.json').write_text(json.dumps(jobs))
    receipt = dict(run=run, attempt=info['run_attempt'], commit=commit, artifact=aid,
                   digest=item['digest'], size=item['size_in_bytes'])
    (out / 'receipt.json').write_text(json.dumps(receipt))
    print('Verified 13 files:', receipt)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    prep = commands.add_parser('prepare')
    prep.add_argument('version')
    prep.add_argument('mac', type=Path)
    prep.add_argument('home', type=Path)
    recv = commands.add_parser('receive')
    for arg in ('repo', 'run', 'commit', 'branch'):
        recv.add_argument(arg)
    for arg in ('config', 'home', 'output'):
        recv.add_argument(arg, type=Path)
    for name in ('check', 'manifest', 'collect', 'prior', 'deliver'):
        commands.add_parser(name)
    args = parser.parse_args()
    if args.command == 'prepare':
        print(json.dumps(prepare(args.version, args.mac, args.home), indent=2))
    elif args.command == 'receive':
        receive(args)
    else:
        config = json.loads(CONFIG.read_bytes())
        check_version(config['version'])
        if args.command == 'check':
            encrypt(config, b'Relay delivery preflight')
        elif args.command == 'manifest':
            root = Path('build/remote')
            result = manifest(config, root)
            (root / 'servers.json').write_text(json.dumps(result, indent=2) + '\n')
            (root / 'VERSION').write_text(result['version'] + '\n')
        elif args.command == 'collect':
            collect(config, Path('dist'), Path('remote-assets'))
        else:
            runner(config, args.command == 'prior')


if __name__ == '__main__':
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(f'{error.cmd[0]} failed (exit {error.returncode})')
    except (ValueError, RuntimeError) as error:
        sys.exit(str(error))
