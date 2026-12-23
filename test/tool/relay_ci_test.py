"""Offline regression tests: python3 -I test/tool/relay_ci_test.py"""

import contextlib
import fnmatch
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch
import zipfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tool'))
import relay_ci as ci

VERSION = '8.2.1+93'
BRANCH = 'ci/relay-build-8.2.1-93'
COMMIT = 'a' * 40
REPO = 'example/repo'
RUN = '123'
URL = 'https://example.blob.core.windows.net/artifact?sig=private-link'
TOKEN = 'fixture-token'
ITEM = dict(id=42, name='relay-bundle-123', size_in_bytes=123, expired=False,
            digest='sha256:' + 'b' * 64, workflow_run=dict(id=123, head_sha=COMMIT, head_branch=BRANCH))


class ActionsTest(unittest.TestCase):
    def test_workflow_inputs_exclude_both_old_and_new_bundle(self):
        workflow = (ROOT / ci.WORKFLOW).read_text()
        collect, delivery = workflow.split('\n  collect:\n')[1].split('\n  deliver:\n')
        inputs = {f'relay-{p}-{a}' for p in ('windows', 'linux') for a in ('x64', 'arm64')}
        artifacts = inputs | {'relay-windows-linux-8.2.1-93', ITEM['name']}
        self.assertEqual(len(fnmatch.filter(artifacts, 'relay-windows-*')), 3)
        self.assertNotIn('pattern:', collect)
        self.assertEqual(set(re.findall(r'name: (relay-\S+)\n +path: dist', collect)), inputs)
        self.assertIn('artifact-ids: ${{ steps.existing.outputs.id }}', collect)
        self.assertNotIn('overwrite:', collect)
        self.assertIn('needs: collect', delivery)
        self.assertIn('name: ' + ci.DELIVER, delivery)
        self.assertNotIn('upload-artifact', delivery)

    def test_metadata_is_bound_to_current_run_and_commit(self):
        def lookup(items, **kwargs):
            with patch.object(ci, 'request', return_value=dict(total_count=len(items), artifacts=items)):
                return ci.bundle(REPO, RUN, COMMIT, BRANCH, optional=True, **kwargs)
        other = dict(ITEM, name='relay-windows-linux-8.2.1-93')
        self.assertIsNone(lookup([other]))
        self.assertEqual(lookup([ITEM, other], expected='42'), ITEM)
        for changes in [dict(expired=True), dict(digest=''), dict(size_in_bytes=0),
                        *(dict(workflow_run={**ITEM['workflow_run'], **delta}) for delta in
                          [dict(head_sha='f' * 40), dict(id=999), dict(head_branch='main')])]:
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                lookup([dict(ITEM, **changes)])
        with self.assertRaises(ValueError):
            lookup([ITEM, ITEM])
        with self.assertRaises(ValueError):
            lookup([ITEM], expected='43')

    @patch('time.sleep')
    def test_deliver_only_retry_without_cached_job_outputs(self, sleep):
        env = dict(GITHUB_REPOSITORY=REPO, GITHUB_RUN_ID=RUN, GITHUB_REF_NAME=BRANCH,
                   GITHUB_SHA=COMMIT, GH_TOKEN=TOKEN, ARTIFACT_ID='')
        replies = [dict(total_count=0, artifacts=[]), dict(total_count=1, artifacts=[ITEM]), URL]
        out = io.StringIO()
        with patch.dict(os.environ, env), patch.object(ci, 'request', side_effect=replies) as get, \
                patch.object(ci, 'encrypt', return_value=b'ciphertext') as encrypt, contextlib.redirect_stdout(out):
            ci.runner({}, False)
        get.assert_called_with(REPO, 'actions/artifacts/42/zip', TOKEN, redirect=True)
        encrypt.assert_called_once_with({}, URL.encode())
        self.assertIn('::relay-v1:42:', out.getvalue())
        self.assertNotIn(URL, out.getvalue())
        self.assertNotIn(TOKEN, out.getvalue())
        sleep.assert_called_with(5)

    def test_http_retry_and_redaction(self):
        for statuses in [[404, 503, 302], [502] * 4, [403], [401], [410]]:
            log = io.StringIO()
            responses = [Mock(status=status, getheader=Mock(return_value=URL)) for status in statuses]
            with self.subTest(statuses=statuses), patch('http.client.HTTPSConnection') as client, \
                    patch('time.sleep') as pause, contextlib.redirect_stderr(log):
                client.return_value.getresponse.side_effect = responses
                if statuses[-1] == 302:
                    self.assertEqual(ci.request(REPO, 'zip', TOKEN, True), URL)
                else:
                    with self.assertRaises(RuntimeError):
                        ci.request(REPO, 'zip', TOKEN, True)
                self.assertEqual([c.args[0] for c in pause.call_args_list], list(ci.BACKOFF[:len(statuses)]))
                self.assertEqual(client.call_count, len(statuses))
                self.assertIn('HTTP ' + str(statuses[-1]), log.getvalue())
                self.assertNotIn(TOKEN, log.getvalue())
                self.assertNotIn(URL, log.getvalue())

    def test_prior_returns_existing_id_or_empty_without_requesting_link(self):
        with tempfile.TemporaryDirectory() as tmp:
            output = Path(tmp) / 'outputs'
            env = dict(GITHUB_REPOSITORY=REPO, GITHUB_RUN_ID=RUN, GITHUB_REF_NAME=BRANCH,
                       GITHUB_SHA=COMMIT, GH_TOKEN=TOKEN, GITHUB_OUTPUT=str(output))
            replies = [dict(total_count=0, artifacts=[]), dict(total_count=1, artifacts=[ITEM])]
            with patch.dict(os.environ, env), patch.object(ci, 'request', side_effect=replies):
                ci.runner({}, True)
                ci.runner({}, True)
            self.assertEqual(output.read_text(), 'id=\nid=42\n')

    def test_failed_or_missing_launch_never_authorizes_download(self):
        failed = dict(run_id=123, head_sha=COMMIT, conclusion='failure', steps=[])
        with self.assertRaisesRegex(ValueError, 'Unsuccessful'):
            ci.delivery_job([failed], RUN, COMMIT)
        with self.assertRaisesRegex(ValueError, 'launch checks'):
            ci.delivery_job([dict(failed, conclusion='success')], RUN, COMMIT)

    def test_unsafe_redirects_rejected(self):
        for url in [URL.replace('https:', 'http:'), URL.replace('example.', 'user@example.'),
                    URL.replace('.net/', '.net.evil/'), URL + '\n', URL + '"', URL + '\\', None]:
            with self.subTest(url=url), self.assertRaises(ValueError):
                ci.checked_url(url)


class PackageTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.remote = self.root / 'remote'
        self.remote.mkdir()
        native = {}
        for platform in ci.PLATFORMS:
            raw = platform.encode()
            gz = gzip.compress(raw, mtime=0)
            (self.remote / f'baocode-server-{platform}.gz').write_bytes(gz)
            if platform in ci.DARWIN:
                native[platform] = [hashlib.sha256(raw).hexdigest(), len(gz), hashlib.sha256(gz).hexdigest()]
        self.config = dict(version=VERSION, native=native)
        result = ci.manifest(self.config, self.remote)
        self.assertRegex(result['version'], r'^8\.2\.1\.93-[0-9a-f]{12}$')
        (self.remote / 'servers.json').write_text(json.dumps(result))
        (self.remote / 'VERSION').write_text(result['version'] + '\n')

    def inputs(self, name):
        dest = self.root / name
        dest.mkdir()
        for suffix in ci.INSTALLERS:
            (dest / ('1元中转-8.2.1-' + suffix)).write_text(suffix)
        return dest

    def archive(self):
        dist = self.inputs('dist')
        ci.collect(self.config, dist, self.remote)
        path = self.root / 'test.zip'
        with zipfile.ZipFile(path, 'w') as z:
            for f in dist.iterdir():
                z.write(f, f.name)
        return path

    def test_collect_rerun_requires_byte_identical_files(self):
        ci.extract(self.config, self.archive(), self.root / 'prior')
        rerun = self.inputs('rerun')
        ci.collect(self.config, rerun, self.remote)
        workflow = (ROOT / ci.WORKFLOW).read_text()
        self.assertIn('run: diff -qr dist prior', workflow)
        compare = ['diff', '-qr', rerun, self.root / 'prior']
        subprocess.run(compare, check=True)
        self.assertEqual(len(list(rerun.iterdir())), 13)
        next(rerun.glob('*.exe')).write_bytes(b'changed')
        self.assertEqual(subprocess.run(compare, capture_output=True).returncode, 1)
        with self.assertRaisesRegex(ValueError, 'Checksum'):
            ci.verify_files(self.config, rerun)

    def test_mixed_inputs_and_changed_component_fail_closed(self):
        mixed = self.inputs('mixed')
        (mixed / 'MxouaiRelay-8.2.1-windows-arm64.exe').touch()
        with self.assertRaisesRegex(ValueError, 'four original'):
            ci.collect(self.config, mixed, self.remote)
        (self.remote / 'baocode-server-linux-x64.gz').write_bytes(gzip.compress(b'wrong'))
        with self.assertRaisesRegex(ValueError, 'server version'):
            ci.collect(self.config, self.inputs('clean'), self.remote)

    def test_reject_extra_zip_member_before_extraction(self):
        archive = self.archive()
        with zipfile.ZipFile(archive, 'a') as z:
            z.writestr('../outside', 'unexpected')
        with self.assertRaisesRegex(ValueError, 'ZIP'):
            ci.extract(self.config, archive, self.root / 'unpacked')
        self.assertFalse((self.root / 'unpacked').exists())

    @unittest.skipUnless(shutil.which('gpg'), 'needs GnuPG on Linux')
    def test_encrypted_delivery_and_receiver(self):
        archive = self.archive()
        home = self.root / 'gpg'
        config = ci.prepare(VERSION, self.remote, home)
        self.assertEqual(config['native'], self.config['native'])
        config_path = self.root / 'config.json'
        config_path.write_text(json.dumps(config))
        item = dict(ITEM, digest='sha256:' + hashlib.sha256(archive.read_bytes()).hexdigest(), size_in_bytes=archive.stat().st_size)
        env = dict(GITHUB_REPOSITORY=REPO, GITHUB_RUN_ID=RUN, GITHUB_REF_NAME=BRANCH,
                   GITHUB_SHA=COMMIT, GH_TOKEN=TOKEN, ARTIFACT_ID='42')
        artifacts = dict(total_count=1, artifacts=[item])
        out = io.StringIO()
        with patch.dict(os.environ, env), patch.object(ci, 'request', side_effect=[artifacts, URL]), \
                contextlib.redirect_stdout(out):
            ci.runner(config, False)
        self.assertNotIn(URL, out.getvalue())
        info = dict(head_branch=BRANCH, head_sha=COMMIT, path=ci.WORKFLOW, event='push', id=123,
                    status='completed', conclusion='success', run_attempt=2)
        def job(name, steps=()):
            return dict(id=77, name=name, run_id=123, head_sha=COMMIT, run_attempt=2,
                        conclusion='success', steps=steps)
        launch = dict(name='Install and launch the packaged app', conclusion='success')
        jobs = [job(f'Build {p} installer ({a})', [launch]) for p in ('Windows', 'Linux') for a in ('x64', 'arm64')]
        jobs += [job(ci.DELIVER), job('Verify and collect Windows, Linux and server artifacts')]
        notice = dict(message=out.getvalue().split('::')[-1])
        output = self.root / 'received'
        args = Mock(repo=REPO, commit=COMMIT, run=RUN, branch=BRANCH, home=home, config=config_path, output=output)
        real_run = subprocess.run
        def download(cmd, **kwargs):
            if cmd[0] != 'curl':
                return real_run(cmd, **kwargs)
            self.assertNotIn(URL, cmd)
            self.assertEqual(kwargs['input'], f'url = "{URL}"\n'.encode())
            shutil.copyfile(archive, cmd[cmd.index('-o') + 1])
        replies = [info, {'jobs': jobs, 'total_count': len(jobs)}, [notice], artifacts]
        with patch.object(ci, 'request', side_effect=replies), patch('subprocess.run', side_effect=download):
            ci.receive(args)
        receipt = json.loads((output / 'receipt.json').read_text())
        self.assertEqual(receipt['digest'], item['digest'])
        self.assertEqual(receipt['attempt'], 2)
        self.assertEqual(len(list((output / 'github').iterdir())), 13)


if __name__ == '__main__':
    unittest.main()
