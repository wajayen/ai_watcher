import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path

from build_mirrors import china_mirror_environment, mirrored_pub_lockfile
from app_build import BuildVariant, add_variant_argument
from build_context import capture_build, CONTEXT_KEY


def prepare_nuget(environment):
    if os.name != 'nt' or shutil.which('nuget', path=environment.get('PATH')):
        return
    directory = Path(tempfile.gettempdir()) / 'watcher-tools' / 'nuget-6.14.0'
    directory.mkdir(parents=True, exist_ok=True)
    executable = directory / 'nuget.exe'
    if not executable.is_file():
        temporary = directory / 'nuget.download'
        try:
            with urllib.request.urlopen('https://dist.nuget.org/win-x86-commandline/v6.14.0/nuget.exe', timeout=45) as response, temporary.open('wb') as output:
                shutil.copyfileobj(response, output)
            temporary.replace(executable)
        finally:
            temporary.unlink(missing_ok=True)
    verification = {key: value for key, value in environment.items() if key.upper() != 'PSMODULEPATH'}
    verification['WATCHER_NUGET_EXECUTABLE'] = str(executable)
    subprocess.run(['powershell', '-NoProfile', '-NonInteractive', '-Command',
                    "$signature = Get-AuthenticodeSignature -LiteralPath $env:WATCHER_NUGET_EXECUTABLE; if ($signature.Status -ne 'Valid') { throw 'NuGet signature verification failed' }"],
                   env=verification, check=True)
    environment['PATH'] = str(directory) + os.pathsep + environment.get('PATH', '')


root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--cn-mirrors', action='store_true', help='使用 Flutter 中国镜像')
add_variant_argument(parser)
options = parser.parse_args()
context = capture_build(root, options.all_sources)
variant = BuildVariant(options.all_sources, (context['version'], context['buildNumber']))
environment = os.environ.copy()
prepare_nuget(environment)
environment[CONTEXT_KEY] = json.dumps(context)
environment.setdefault('GOPROXY', 'https://goproxy.cn,direct')
environment.setdefault('GOSUMDB', 'off')
flutter = shutil.which('flutter')
if not flutter:
    raise SystemExit('请先将 Flutter SDK 的 bin 目录加入 PATH。')
with china_mirror_environment(environment, options.cn_mirrors, gradle=False) as env:
    with mirrored_pub_lockfile(root, env):
        context['sourceDigest'] = capture_build(root, options.all_sources)['sourceDigest']
        env[CONTEXT_KEY] = json.dumps(context)
        subprocess.run([sys.executable, str(root / 'scripts' / 'build_native.py'), '--platform', 'windows', *variant.arguments],
                       cwd=root, env=env, check=True)
        subprocess.run([flutter, 'pub', 'get', '--enforce-lockfile'], cwd=root, env=env, check=True)
        subprocess.run([flutter, 'build', 'windows', '--release', '--no-pub', *variant.flutter_arguments], cwd=root, env=env, check=True)
        subprocess.run([sys.executable, str(root / 'scripts' / 'package_release.py'), '--platform', 'windows', *variant.arguments],
                       cwd=root, env=env, check=True)
