import argparse
import json
import os
import shutil
import sys
from pathlib import Path

from build_mirrors import china_mirror_environment, mirrored_pub_lockfile
from app_build import BuildVariant, add_variant_argument
from build_context import capture_build, CONTEXT_KEY
from build_runner import run_build

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--cn-mirrors', action='store_true', help='使用 Flutter 中国镜像')
parser.add_argument('--build-timeout', type=int, default=1800, help='每個建置步驟的最長秒數（60–7200）')
add_variant_argument(parser)
parser.set_defaults(all_sources=True)
parser.add_argument('--no-all-sources', action='store_false', dest='all_sources',
                    help='Build Windows viewer with only Hongguo source')
options = parser.parse_args()
if not 60 <= options.build_timeout <= 7200:
    parser.error('--build-timeout 必須介於 60 與 7200 秒')
context = capture_build(root, options.all_sources)
variant = BuildVariant(options.all_sources, (context['version'], context['buildNumber']))
environment = os.environ.copy()
environment[CONTEXT_KEY] = json.dumps(context)
environment.setdefault('GOPROXY', 'https://goproxy.cn,direct')
environment.setdefault('GOSUMDB', 'off')
flutter = shutil.which('flutter')
if not flutter:
    raise SystemExit('请先将 Flutter SDK 的 bin 目录加入 PATH。')
with china_mirror_environment(environment, options.cn_mirrors, gradle=False) as env:
    with mirrored_pub_lockfile(root, env):
        context['sourceDigest'] = capture_build(root, options.all_sources)['sourceDigest']
        variant = BuildVariant(options.all_sources, (context['version'], context['buildNumber']), context['sourceDigest'])
        env[CONTEXT_KEY] = json.dumps(context)
        run_build([sys.executable, str(root / 'scripts' / 'build_native.py'), '--platform', 'windows', *variant.arguments], root=root, environment=env, platform='windows-native', timeout_seconds=options.build_timeout)
        run_build([flutter, 'pub', 'get', '--enforce-lockfile'], root=root, environment=env, platform='windows-pub', timeout_seconds=options.build_timeout)
        run_build([flutter, 'build', 'windows', '--release', '--no-pub', *variant.flutter_arguments], root=root, environment=env, platform='windows', timeout_seconds=options.build_timeout)
        run_build([sys.executable, str(root / 'scripts' / 'package_release.py'), '--platform', 'windows', *variant.arguments], root=root, environment=env, platform='windows-package', timeout_seconds=options.build_timeout)
