import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import setup_windows_toolchain as toolchain
from smoke_windows import player_environment


class WindowsToolchainTest(unittest.TestCase):
    def test_packaged_player_cannot_find_sdk_dlls_in_path(self):
        with patch.dict('os.environ', {'PATH': 'private-development-sdk'}):
            environment = player_environment('.')
            self.assertNotIn('private-development-sdk', environment['PATH'])
            self.assertIn('System32', environment['PATH'])

    def test_modified_archive_cannot_be_installed(self):
        with tempfile.TemporaryDirectory() as directory:
            file = Path(directory) / 'synthetic.7z'
            file.write_bytes(b'synthetic toolchain')
            with patch.object(toolchain, 'SHA256', hashlib.sha256(file.read_bytes()).hexdigest()):
                toolchain.validate_archive(file)
                file.write_bytes(b'changed toolchain')
                with self.assertRaises(ValueError):
                    toolchain.validate_archive(file)

    def test_archive_paths_cannot_escape_toolchain_directory(self):
        toolchain.validate_entries(['mingw64/', 'mingw64/bin/gcc.exe'])
        for name in ['../outside', '/outside', 'C:/outside', 'mingw64/../../outside', 'mingw64/..\\..\\outside']:
            with self.subTest(name=name), self.assertRaises(ValueError):
                toolchain.validate_entries([name])
