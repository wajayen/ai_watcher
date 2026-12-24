#!/usr/bin/env python3
"""sync_release.py 單元測試：版號解析與尾數 0／5 觸發判斷。"""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from sync_release import read_version, should_sync


class SyncReleaseTest(unittest.TestCase):
    def test_read_version_parses_patch(self):
        patch, build = read_version('version: 0.6.70+60070\n')
        self.assertEqual((patch, build), (70, 60070))

    def test_read_version_rejects_missing(self):
        with self.assertRaises(ValueError):
            read_version('name: watcher\n')

    def test_should_sync_only_zero_or_five(self):
        for patch in (60, 65, 70, 75, 80):
            self.assertTrue(should_sync(patch), patch)
        for patch in (61, 66, 71, 72, 79):
            self.assertFalse(should_sync(patch), patch)


if __name__ == '__main__':
    unittest.main()
