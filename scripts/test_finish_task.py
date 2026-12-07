import tempfile
import unittest
from pathlib import Path

from finish_task import finish_task, git
from source_manifest import REQUIRED_FILES


class TaskSnapshotTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='duanju-snapshot-test-')
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.source = self.root / '源码'
        for name in REQUIRED_FILES:
            self.write(self.source / name, name)
        self.write(self.source / 'pubspec.yaml', 'name: synthetic_app\nversion: 0.1.3+4\n')
        git(self.source, 'init', '--initial-branch=main')
        git(self.source, 'config', 'user.name', 'Snapshot Test')
        git(self.source, 'config', 'user.email', 'snapshot@example.test')

    def write(self, path, content):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding='utf-8')

    def test_clean_source_snapshot_has_annotated_tag_and_no_build_dependencies(self):
        self.write(self.source / 'lib/电视.dart', '电视界面')
        self.write(self.source / 'build/app.apk', 'compiled binary')
        self.write(self.source / 'android/key.properties', 'private settings')
        result = finish_task(self.source, '完成电视界面')
        self.assertEqual(result.tag, 'v0.1.3')
        self.assertTrue(result.created_commit)
        self.assertEqual(git(self.source, 'cat-file', '-t', result.tag).stdout.strip(), 'tag')
        self.assertEqual(git(self.source, 'rev-parse', result.tag + '^{commit}').stdout.strip(), result.commit)
        self.assertEqual(git(self.source, 'show', result.tag + ':lib/电视.dart').stdout, '电视界面')
        self.assertTrue((self.source / 'build/app.apk').exists())
        self.assertTrue((self.source / 'android/key.properties').exists())
        tracked = git(self.source, 'ls-tree', '-r', '--name-only', result.tag).stdout.splitlines()
        self.assertNotIn('build/app.apk', tracked)
        self.assertNotIn('android/key.properties', tracked)
        git(self.source, 'diff', '--quiet', 'HEAD')

    def test_old_tag_restores_exact_source_including_deleted_files(self):
        self.write(self.source / 'lib/old.dart', 'old behavior')
        first = finish_task(self.source, '第一版')
        self.write(self.source / 'lib/main.dart', 'next behavior')
        self.write(self.source / 'pubspec.yaml', 'name: synthetic_app\nversion: 0.1.4+5\n')
        (self.source / 'lib/old.dart').unlink()
        second = finish_task(self.source, '第二版')
        self.assertEqual(second.tag, 'v0.1.4')
        self.assertNotEqual(first.commit, second.commit)
        self.assertEqual(git(self.source, 'show', first.tag + ':lib/main.dart').stdout, 'lib/main.dart')
        self.assertEqual(git(self.source, 'show', first.tag + ':lib/old.dart').stdout, 'old behavior')
        self.assertNotIn('lib/old.dart', git(self.source, 'ls-tree', '-r', '--name-only', second.tag).stdout)
        self.assertEqual(git(self.source, 'show', second.tag + ':lib/main.dart').stdout, 'next behavior')

    def test_repeated_version_does_not_move_tag_and_unchanged_snapshot_is_reused(self):
        first = finish_task(self.source, '第一版')
        reused = finish_task(self.source, '核对第一版')
        self.assertFalse(reused.created_commit)
        self.assertEqual(reused.tag, first.tag)
        self.write(self.source / 'lib/main.dart', 'fixed behavior')
        fixed = finish_task(self.source, '同版本修復')
        self.assertTrue(fixed.tag.startswith('v0.1.3-task-'))
        self.assertEqual(git(self.source, 'rev-parse', first.tag + '^{commit}').stdout.strip(), first.commit)
        self.assertEqual(git(self.source, 'rev-parse', fixed.tag + '^{commit}').stdout.strip(), fixed.commit)

    def test_existing_explicit_tag_preserves_tag_and_current_edit(self):
        snapshot = finish_task(self.source, '完成')
        self.write(self.source / 'lib/main.dart', 'current edit')
        with self.assertRaisesRegex(ValueError, 'tag 已存在'):
            finish_task(self.source, '重复 tag', tag=snapshot.tag)
        self.assertEqual((self.source / 'lib/main.dart').read_text(encoding='utf-8'), 'current edit')
        self.assertEqual(git(self.source, 'rev-parse', snapshot.tag + '^{commit}').stdout.strip(), snapshot.commit)

    def test_working_in_published_repository_keeps_local_build_files_untracked(self):
        self.write(self.source / 'build/app.apk', 'local build')
        self.write(self.source / 'lib/main.dart', 'edited in ai_watcher')
        result = finish_task(self.source, '直接开发')
        self.assertTrue(result.created_commit)
        self.assertEqual((self.source / 'build/app.apk').read_text(), 'local build')
        tracked = git(self.source, 'ls-tree', '-r', '--name-only', result.tag).stdout
        self.assertNotIn('build/app.apk', tracked)


if __name__ == '__main__':
    unittest.main()
