import argparse
import json
import os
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
parser.add_argument('--cn-mirrors', action='store_true', help='使用 Flutter 中国镜像')
add_variant_argument(parser)
options = parser.parse_args()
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
        subprocess.run([sys.executable, str(root / 'scripts' / 'build_native.py'), '--platform', 'windows', *variant.arguments],
                       cwd=root, env=env, check=True)
        subprocess.run([flutter, 'pub', 'get', '--enforce-lockfile'], cwd=root, env=env, check=True)
        run_build([flutter, 'build', 'windows', '--release', '--no-pub', *variant.flutter_arguments], root=root, environment=env, platform='windows')
        subprocess.run([sys.executable, str(root / 'scripts' / 'package_release.py'), '--platform', 'windows', *variant.arguments],
                       cwd=root, env=env, check=True)
