import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from build_context import CONTEXT_KEY, capture_build, validate_build


class BuildContextTests(unittest.TestCase):
    def test_changed_source_or_commit_is_rejected(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            manifest = root / 'pubspec.yaml'
            source = root / 'main.dart'
            manifest.write_text('version: 0.4.45\n', encoding='utf-8')
            source.write_text('original', encoding='utf-8')
            with patch('build_context.source_files', return_value={'pubspec.yaml', 'main.dart'}), \
                    patch('build_context.subprocess.check_output', side_effect=lambda args, **kwargs: 'abc\n' if 'rev-parse' in args else ''):
                context = capture_build(root, True)
                environment = {CONTEXT_KEY: json.dumps(context)}
                self.assertEqual(validate_build(root, environment, True), context)
                source.write_text('changed', encoding='utf-8')
                with self.assertRaisesRegex(ValueError, 'sourceDigest'):
                    validate_build(root, environment, True)
                source.write_text('original', encoding='utf-8')
                context['baseCommit'] = 'different'
                with self.assertRaisesRegex(ValueError, 'baseCommit'):
                    validate_build(root, {CONTEXT_KEY: json.dumps(context)}, True)


if __name__ == '__main__':
    unittest.main()
