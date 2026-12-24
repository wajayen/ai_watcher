import argparse
import json
import os
import platform
import shutil
import sys
from pathlib import Path

from build_mirrors import china_mirror_environment, mirrored_pub_lockfile
from app_build import BuildVariant, add_variant_argument
from build_context import capture_build, CONTEXT_KEY
from build_runner import run_build

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--abi', action='append', choices=['armeabi-v7a', 'arm64-v8a'])
parser.add_argument('--cn-mirrors', action='store_true', help='使用 Flutter 中国镜像和阿里云 Maven 镜像')
parser.add_argument('--build-timeout', type=int, default=1800, help='每個建置步驟的最長秒數（60–7200）')
add_variant_argument(parser)
parser.set_defaults(all_sources=True)
parser.add_argument('--no-all-sources', action='store_false', dest='all_sources',
                    help='Build Android viewer with only Hongguo source')
options = parser.parse_args()
if not 60 <= options.build_timeout <= 7200:
    parser.error('--build-timeout 必須介於 60 與 7200 秒')
context = capture_build(root, options.all_sources)
variant = BuildVariant(options.all_sources, (context['version'], context['buildNumber']))
abis = options.abi or ['armeabi-v7a', 'arm64-v8a']
environment = os.environ.copy()
environment[CONTEXT_KEY] = json.dumps(context)
if platform.system() == 'Darwin':
    environment['LANG'] = 'en_US.UTF-8'
    environment['LC_ALL'] = 'en_US.UTF-8'
environment.setdefault('GOPROXY', 'https://goproxy.cn,direct')
environment.setdefault('GOSUMDB', 'off')
flutter = shutil.which('flutter')
if not flutter:
    raise SystemExit('请先将 Flutter SDK 的 bin 目录加入 PATH。')
abi_args = [item for abi in abis for item in ['--abi', abi]]
with china_mirror_environment(environment, options.cn_mirrors) as env, mirrored_pub_lockfile(root, env):
    context['sourceDigest'] = capture_build(root, options.all_sources)['sourceDigest']
    variant = BuildVariant(options.all_sources, (context['version'], context['buildNumber']), context['sourceDigest'])
    env[CONTEXT_KEY] = json.dumps(context)
    if options.cn_mirrors:
        print('本次构建启用国内依赖镜像，保留官方 Maven 仓库备用。', flush=True)
    run_build([sys.executable, str(root / 'scripts' / 'build_native.py'), '--platform', 'android', *abi_args, *variant.arguments], root=root, environment=env, platform='android-native', timeout_seconds=options.build_timeout)
    run_build([flutter, 'pub', 'get', '--enforce-lockfile'], root=root, environment=env, platform='android-pub', timeout_seconds=options.build_timeout)
    run_build([sys.executable, str(root / 'scripts' / 'patch_rar_plugin.py')], root=root, environment=env, platform='android-pub', timeout_seconds=options.build_timeout)
    build_args = [flutter, 'build', 'apk', '--release', '--split-per-abi', '--no-pub', *variant.flutter_arguments]
    targets = {'armeabi-v7a': 'android-arm', 'arm64-v8a': 'android-arm64'}
    build_args += ['--target-platform', ','.join(targets[abi] for abi in abis)]
    run_build(build_args, root=root, environment=env, platform='android', timeout_seconds=options.build_timeout)
    run_build([sys.executable, str(root / 'scripts' / 'package_release.py'), '--platform', 'android', *abi_args, *variant.arguments], root=root, environment=env, platform='android-package', timeout_seconds=options.build_timeout)
