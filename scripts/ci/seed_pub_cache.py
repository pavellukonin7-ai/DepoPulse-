"""Download only SHA256-pinned public pub.dev archives; never use cloud credentials.

This is a bootstrap for a subsequent network-isolated `flutter pub get --offline`.
It does not invoke Dart, Flutter, gcloud, ADC or any metadata discovery library.
"""
import argparse
import concurrent.futures
import hashlib
import io
import pathlib
import re
import tarfile
import urllib.parse
import urllib.request


def packages(lock):
    text = pathlib.Path(lock).read_text()
    result = {}
    sections = re.split(r'^  ([a-z][a-z0-9_]*|_[a-z0-9_]+):\s*$', text, flags=re.M)
    for index in range(1, len(sections), 2):
        name, body = sections[index:index + 2]
        if not re.search(r'^    source: hosted\s*$', body, re.M):
            continue
        def field(key):
            found = re.search(r'^\s+' + key + r':\s*[\"\']?([^\s\"\']+)[\"\']?\s*$', body, re.M)
            if not found:
                raise ValueError(f'Missing {key} for {name}')
            return found.group(1)
        version, digest, host = field('version'), field('sha256'), field('url')
        if host != 'https://pub.dev':
            raise ValueError('Only locked public pub.dev packages are allowed')
        if not re.fullmatch(r'[0-9][0-9a-zA-Z.+-]*', version) or not re.fullmatch(r'[0-9a-f]{64}', digest):
            raise ValueError('Invalid locked package identity')
        result[(name, version)] = digest
    return result


def extract(raw, destination):
    destination = pathlib.Path(destination).resolve()
    with tarfile.open(fileobj=io.BytesIO(raw), mode='r:gz') as archive:
        members = archive.getmembers()
        if sum(item.size for item in members) > 256 * 1024 * 1024:
            raise ValueError('Unexpected package size')
        for item in members:
            target = (destination / item.name).resolve()
            if not target.is_relative_to(destination) or not (item.isdir() or item.isfile()):
                raise ValueError('Unsafe package archive')
        for item in members:
            target = destination / item.name
            if item.isdir():
                target.mkdir(parents=True, exist_ok=True)
            elif item.isfile():
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(archive.extractfile(item).read())
                target.chmod(item.mode & 0o755)


class PublicOnlyRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, request, response, code, message, headers, url):
        parsed = urllib.parse.urlsplit(url)
        if (parsed.scheme != 'https' or parsed.hostname not in {'pub.dev', 'storage.googleapis.com'}
                or parsed.username or parsed.password or parsed.port not in (None, 443)):
            raise ValueError('Package redirect outside the public allowlist')
        return super().redirect_request(request, response, code, message, headers, url)


def seed(cache, entry):
    (name, version), expected = entry
    folder = cache / 'hosted' / 'pub.dev' / f'{name}-{version}'
    receipt = cache / 'hosted-hashes' / 'pub.dev' / f'{name}-{version}.sha256'
    if folder.joinpath('pubspec.yaml').is_file() and receipt.is_file() and receipt.read_text().strip() == expected:
        return
    url = f'https://pub.dev/api/archives/{name}-{version}.tar.gz'
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), PublicOnlyRedirect())
    with opener.open(url, timeout=45) as response:
        raw = response.read(128 * 1024 * 1024 + 1)
    if len(raw) > 128 * 1024 * 1024 or hashlib.sha256(raw).hexdigest() != expected:
        raise ValueError(f'Package checksum mismatch: {name}-{version}')
    extract(raw, folder)
    receipt.parent.mkdir(parents=True, exist_ok=True)
    receipt.write_text(expected)
    print(f'Verified public package: {name}-{version}', flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--cache', required=True, type=pathlib.Path)
    parser.add_argument('locks', nargs='+', type=pathlib.Path)
    args = parser.parse_args()
    selected = {}
    for lock in args.locks:
        for identity, digest in packages(lock).items():
            if identity in selected and selected[identity] != digest:
                raise ValueError('Conflicting lockfile hashes')
            selected[identity] = digest
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        list(pool.map(lambda item: seed(args.cache, item), selected.items()))
    print('Public cache complete; resolve dependencies only with networking disabled.')


if __name__ == '__main__':
    main()
