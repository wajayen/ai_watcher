import json
import os
import re
import shutil
import subprocess
from pathlib import Path


def format_sources(root):
    configured = os.environ.get('WATCHER_FLUTTER')
    flutter = configured or shutil.which('flutter')
    if not flutter and os.name == 'nt':
        match = re.search(r'set "PATH=([^;]+)', (root / 'build_apk.bat').read_text(encoding='utf-8'), re.I)
        if match:
            flutter = str(Path(match.group(1)) / 'flutter.bat')
    if not flutter or not Path(flutter).is_file():
        raise ValueError('請設定 Flutter PATH 或 WATCHER_FLUTTER 後再保存版本')
    pins = set(re.findall(r"flutter-version: ['\"]([^'\"]+)",
                          (root / '.github/workflows/build.yml').read_text(encoding='utf-8')))
    metadata = json.loads(subprocess.check_output([flutter, '--version', '--machine'],
                                                  cwd=root, text=True, encoding='utf-8'))
    if pins != {metadata['frameworkVersion']}:
        raise ValueError('本機 Flutter 與 CI 不一致：' + metadata['frameworkVersion'] + ' / ' + ', '.join(sorted(pins)))
    dart = Path(flutter).with_name('dart.bat' if os.name == 'nt' else 'dart')
    roots = [name for name in ('lib', 'test', 'integration_test', 'test_driver') if (root / name).is_dir()]
    subprocess.run([str(dart), 'format', *roots], cwd=root, check=True)
    print('FORMAT_SDK_OK Flutter ' + metadata['frameworkVersion'], flush=True)
