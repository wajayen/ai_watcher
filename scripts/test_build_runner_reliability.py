import contextlib
import io
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from build_runner import BuildAttemptTimeout, atomic_report, diagnose, run_build


class BuildReliabilityTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)

    def report(self):
        return json.loads(next((self.root / 'build/build-attempts').glob('*/attempts.json')).read_text())

    def test_prefixed_errors_do_not_hide_recoverable_metadata_or_downloads(self):
        cache = self.root / 'build/app'
        cache.mkdir(parents=True)
        (cache / 'output-metadata.json').write_bytes(b'\x00')
        self.assertEqual(diagnose(self.root, 'android', 'Error: Cannot parse output-metadata.json')[0], 'corrupt-android-metadata')
        self.assertEqual(diagnose(self.root, 'android', 'JSONDecodeError: output-metadata.json')[0], 'corrupt-android-metadata')
        self.assertEqual(diagnose(self.root, 'android', 'Error: Could not GET artifact. Received status code 429')[0], 'transient-artifact-download')
        self.assertEqual(diagnose(self.root, 'android', 'lib/main.dart:10:2: Error: broken syntax; output-metadata.json')[0], 'compile-error')

    def test_attempt_is_durable_before_executor_starts(self):
        def inspect(command, root, environment, log):
            report = self.report()
            self.assertEqual(report['attempts'][0]['state'], 'starting')
            self.assertTrue(report['attempts'][0]['startedAt'])
            self.assertEqual(report['timeoutSeconds'], 1800)
            log.write_text('ok', encoding='utf-8')
            return 0
        run_build(['synthetic'], root=self.root, environment={}, platform='android', executor=inspect)
        self.assertEqual(self.report()['attempts'][0]['state'], 'completed')

    def test_real_child_observes_running_pid_and_complete_json(self):
        code = (
            'import json,os,pathlib,sys,time; root=pathlib.Path(sys.argv[1]); deadline=time.monotonic()+4; valid=False\n'
            'while time.monotonic()<deadline:\n'
            ' data=json.loads(next((root/"build/build-attempts").glob("*/attempts.json")).read_text()); row=data["attempts"][0]\n'
            ' if row["state"]=="running" and row["pid"]==os.getpid(): valid=True; break\n'
            ' time.sleep(.01)\n'
            'sys.exit(0 if valid else 1)'
        )
        run_build([sys.executable, '-c', code, str(self.root)], root=self.root, environment=os.environ.copy(), platform='windows', timeout_seconds=10)
        self.assertTrue(self.report()['ok'])
        self.assertIsInstance(self.report()['attempts'][0]['pid'], int)

    def test_timeout_terminates_child_without_retry(self):
        with self.assertRaises(BuildAttemptTimeout):
            run_build([sys.executable, '-c', 'import time; time.sleep(60)'], root=self.root, environment=os.environ.copy(), platform='windows', timeout_seconds=.3)
        report = self.report()
        self.assertEqual(report['state'], 'timed_out')
        self.assertEqual(len(report['attempts']), 1)
        pid = report['attempts'][0]['pid']
        self.assertIsInstance(pid, int)
        if os.name == 'nt':
            result = subprocess.run(['tasklist.exe', '/FI', f'PID eq {pid}', '/FO', 'CSV', '/NH'], capture_output=True, timeout=10)
            self.assertIsNone(re.search(rb'"' + str(pid).encode() + rb'"', result.stdout))
        else:
            with self.assertRaises(ProcessLookupError):
                os.kill(pid, 0)

    def test_non_utf8_console_does_not_fail_successful_build(self):
        def success(command, root, environment, log):
            log.write_text('√ Built 影片', encoding='utf-8')
            return 0
        buffer = io.BytesIO()
        stream = io.TextIOWrapper(buffer, encoding='cp1252')
        with contextlib.redirect_stdout(stream):
            run_build(['synthetic'], root=self.root, environment={}, platform='windows', executor=success)
        stream.flush()
        self.assertIn(b'BUILD_ATTEMPT', buffer.getvalue())
        self.assertTrue(self.report()['ok'])
        stream.close()

    def test_interrupted_replace_keeps_previous_report_valid(self):
        target = self.root / 'report.json'
        atomic_report(target, {'state': 'running'})
        with patch('build_runner.os.replace', side_effect=OSError('interrupted')):
            with self.assertRaises(OSError):
                atomic_report(target, {'state': 'completed'})
        self.assertEqual(json.loads(target.read_text()), {'state': 'running'})
        self.assertEqual(list(self.root.glob('*.writing')), [])

    def test_source_metadata_does_not_dump_environment(self):
        def success(command, root, environment, log):
            log.write_text('ok')
            return 0
        run_build(['synthetic'], root=self.root, environment={'WATCHER_BUILD_CONTEXT': json.dumps({'version': '0.5.62', 'sourceDigest': 'a' * 64, 'password': 'private'})}, platform='android', executor=success)
        self.assertEqual(self.report()['source'], {'version': '0.5.62', 'sourceDigest': 'a' * 64})
        self.assertNotIn('private', json.dumps(self.report()))

    def test_missing_executable_is_recorded_without_retry(self):
        with self.assertRaises(FileNotFoundError):
            run_build([str(self.root / 'missing-executable')], root=self.root, environment=os.environ.copy(), platform='android')
        self.assertEqual(self.report()['state'], 'failed')
        self.assertEqual(len(self.report()['attempts']), 1)
