import importlib.util
import io
import pathlib
import tarfile
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('seed', pathlib.Path(__file__).parents[2] / 'scripts/ci/seed_pub_cache.py')
seed = importlib.util.module_from_spec(spec)
spec.loader.exec_module(seed)


class PublicCacheSafety(unittest.TestCase):
    def archive(self, name, link=False):
        raw = io.BytesIO()
        with tarfile.open(fileobj=raw, mode='w:gz') as archive:
            item = tarfile.TarInfo(name)
            if link:
                item.type = tarfile.SYMTYPE
                item.linkname = '/etc/passwd'
                archive.addfile(item)
            else:
                item.size = 4
                archive.addfile(item, io.BytesIO(b'test'))
        return raw.getvalue()

    def test_parent_escape_is_rejected_before_writing(self):
        with tempfile.TemporaryDirectory() as root:
            with self.assertRaises(ValueError):
                seed.extract(self.archive('../outside'), pathlib.Path(root) / 'package')
            self.assertFalse((pathlib.Path(root) / 'outside').exists())

    def test_symlinks_are_rejected(self):
        with tempfile.TemporaryDirectory() as root, self.assertRaises(ValueError):
            seed.extract(self.archive('pubspec.yaml', link=True), root)

    def test_private_hosts_are_rejected(self):
        with tempfile.TemporaryDirectory() as root:
            lock = pathlib.Path(root) / 'pubspec.lock'
            lock.write_text('packages:\n  example:\n    source: hosted\n    version: "1.0.0"\n'
                            '    description:\n      sha256: ' + 'a' * 64 + '\n      url: "https://169.254.169.254"\n')
            with self.assertRaises(ValueError):
                seed.packages(lock)


if __name__ == '__main__':
    unittest.main()
