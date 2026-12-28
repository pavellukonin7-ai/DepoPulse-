"""Install the pinned official Flutter SDK on a GitHub-hosted runner."""
import hashlib
import json
import os
import pathlib
import platform
import subprocess
import urllib.request

VERSION = '3.50.4'
BASE = 'https://storage.googleapis.com/flutter_infra_release/releases'
system = {'Linux': 'linux', 'Darwin': 'macos'}[platform.system()]
arch = 'arm64' if platform.machine() in ('arm64', 'aarch64') else 'x64'
with urllib.request.urlopen(f'{BASE}/releases_{system}.json', timeout=60) as response:
    manifest = json.load(response)
if manifest['base_url'].rstrip('/') != BASE:
    raise RuntimeError('Unexpected Flutter release host')
release = next(item for item in manifest['releases']
               if item['version'] == VERSION and item['channel'] == 'stable'
               and item.get('dart_sdk_arch', 'x64') == arch)
archive = release['archive']
if not archive.startswith('stable/') or '..' in archive.split('/'):
    raise RuntimeError('Unexpected archive path')
root = pathlib.Path(os.environ['RUNNER_TEMP'])
target = root / ('flutter.zip' if system == 'macos' else 'flutter.tar.xz')
digest = hashlib.sha256()
with urllib.request.urlopen(f'{BASE}/{archive}', timeout=60) as response, target.open('wb') as output:
    while chunk := response.read(1024 * 1024):
        output.write(chunk)
        digest.update(chunk)
if digest.hexdigest() != release['sha256']:
    target.unlink()
    raise RuntimeError('Flutter SHA256 mismatch')
command = (['unzip', '-q', str(target), '-d', str(root)] if system == 'macos'
           else ['tar', '-xf', str(target), '-C', str(root)])
subprocess.run(command, check=True)
target.unlink()
with open(os.environ['GITHUB_PATH'], 'a') as output:
    output.write(str(root / 'flutter' / 'bin') + '\n')
