import argparse
import json
import os
import platform
import shutil
import subprocess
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
add_variant_argument(parser)
options = parser.parse_args()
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
    subprocess.run([sys.executable, str(root / 'scripts' / 'build_native.py'), '--platform', 'android', *abi_args, *variant.arguments],
                   cwd=root, env=env, check=True)
    subprocess.run([flutter, 'pub', 'get', '--enforce-lockfile'], cwd=root, env=env, check=True)
    build_args = [flutter, 'build', 'apk', '--release', '--split-per-abi', '--no-pub', *variant.flutter_arguments]
    targets = {'armeabi-v7a': 'android-arm', 'arm64-v8a': 'android-arm64'}
    build_args += ['--target-platform', ','.join(targets[abi] for abi in abis)]
    run_build(build_args, root=root, environment=env, platform='android')
    subprocess.run([sys.executable, str(root / 'scripts' / 'package_release.py'), '--platform', 'android', *abi_args, *variant.arguments],
                   cwd=root, env=env, check=True)
