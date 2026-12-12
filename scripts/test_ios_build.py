import unittest
from pathlib import Path

from build_ios import unsigned_xcode_arguments


class UnsignedIOSBuildTests(unittest.TestCase):
    def test_unsigned_build_disables_signing_for_all_xcode_targets(self):
        arguments = unsigned_xcode_arguments(Path('build/derived'), Path('build/result.xcresult'))
        for setting in ('CODE_SIGNING_ALLOWED=NO', 'CODE_SIGNING_REQUIRED=NO',
                        'CODE_SIGN_IDENTITY=', 'DEVELOPMENT_TEAM='):
            self.assertIn(setting, arguments)
        self.assertIn('generic/platform=iOS', arguments)
        self.assertEqual(arguments[arguments.index('-scheme') + 1], 'Runner')
        self.assertEqual(arguments[arguments.index('-resultBundlePath') + 1], str(Path('build/result.xcresult')))


if __name__ == '__main__':
    unittest.main()
