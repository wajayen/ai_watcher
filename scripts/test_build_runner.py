import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from build_runner import diagnose, run_build, safe_cache

class BuildRunnerTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        (self.root / 'lib').mkdir()
        (self.root / 'lib/main.dart').write_text('source')
        self.calls = 0
    def run_failure(self, message, *, succeeds=True):
        def executor(command, root, environment, log):
            self.calls += 1
            log.write_text(message if self.calls == 1 or not succeeds else 'Built successfully', encoding='utf-8')
            return 0 if self.calls == 2 and succeeds else 1
        return executor
    def manifest(self):
        return json.loads(next((self.root / 'build/build-attempts').glob('*/attempts.json')).read_text())
    def test_corrupt_metadata_rebuilds_once_and_preserves_source(self):
        cache = self.root / 'build/app/intermediates/package/release'
        cache.mkdir(parents=True)
        (cache / 'output-metadata.json').write_bytes(b'\x00')
        run_build(['flutter'], root=self.root, environment={}, platform='android', executor=self.run_failure('Cannot parse output-metadata.json'), sleep=lambda _: None)
        self.assertEqual(self.calls, 2)
        self.assertFalse(cache.exists())
        self.assertEqual((self.root / 'lib/main.dart').read_text(), 'source')
        report = self.manifest()
        self.assertTrue(report['ok'])
        self.assertEqual(len(report['attempts']), 2)
        directory = next((self.root / 'build/build-attempts').iterdir())
        self.assertTrue((directory / 'attempt-1.log').exists())
        self.assertTrue((directory / 'attempt-2.log').exists())
    def test_compile_error_does_not_retry_or_clear_cache(self):
        cache = self.root / 'build/app'
        cache.mkdir(parents=True)
        (cache / 'output-metadata.json').write_bytes(b'')
        with self.assertRaises(subprocess.CalledProcessError):
            run_build(['flutter'], root=self.root, environment={}, platform='android', executor=self.run_failure('Error: undefined name; output-metadata.json'))
        self.assertEqual(self.calls, 1)
        self.assertTrue(cache.exists())
    def test_network_throttle_waits_without_cache_deletion_and_is_bounded(self):
        waits = []
        with self.assertRaises(subprocess.CalledProcessError):
            run_build(['flutter'], root=self.root, environment={}, platform='android', executor=self.run_failure('Could not GET artifact. Received status code 429', succeeds=False), sleep=waits.append)
        self.assertEqual(self.calls, 2)
        self.assertEqual(waits, [30])
        self.assertFalse(self.manifest()['ok'])
    def test_valid_metadata_is_not_a_reason_to_rebuild(self):
        cache = self.root / 'build/app'
        cache.mkdir(parents=True)
        (cache / 'output-metadata.json').write_text('{}')
        self.assertEqual(diagnose(self.root, 'android', 'Cannot parse output-metadata.json')[0], 'unclassified')
    def test_cache_paths_cannot_escape_allowlist(self):
        for relative in ['../outside', 'lib', '.', 'build']:
            with self.assertRaises(ValueError):
                safe_cache(self.root, relative)
    def test_linked_cache_is_rejected_without_touching_target(self):
        outside = self.root / 'outside'
        outside.mkdir()
        (outside / 'keep').write_text('untouched')
        (self.root / 'build').mkdir()
        try:
            (self.root / 'build/app').symlink_to(outside, target_is_directory=True)
        except OSError as error:
            self.skipTest(str(error))
        with self.assertRaises(ValueError):
            safe_cache(self.root, 'build/app')
        self.assertEqual((outside / 'keep').read_text(), 'untouched')
    def test_failed_second_attempt_is_not_repeated(self):
        cache = self.root / '.dart_tool/flutter_build'
        cache.mkdir(parents=True)
        with self.assertRaises(subprocess.CalledProcessError):
            run_build(['flutter'], root=self.root, environment={}, platform='windows', executor=self.run_failure('Invalid depfile: cache', succeeds=False))
        self.assertEqual(self.calls, 2)
