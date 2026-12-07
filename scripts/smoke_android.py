import argparse
import functools
import hashlib
import http.server
import json
import os
import re
import secrets
import shutil
import subprocess
import tempfile
import threading
import time
from pathlib import Path


def capture(*args):
    return subprocess.run(
        args, check=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, encoding='utf-8', errors='replace', timeout=60,
    ).stdout


def find_aapt():
    found = shutil.which('aapt')
    if found:
        return found
    sdk = os.environ.get('ANDROID_HOME') or os.environ.get('ANDROID_SDK_ROOT')
    if sdk:
        executable = 'aapt.exe' if os.name == 'nt' else 'aapt'
        candidates = sorted(Path(sdk).glob(f'build-tools/*/{executable}'))
        if candidates:
            return str(candidates[-1])
    raise ValueError('找不到 Android SDK 的 aapt')


def apk_metadata(apk):
    badging = capture(find_aapt(), 'dump', 'badging', str(apk))
    package = re.search(r"^package: name='([\w.]+)' versionCode='(\d+)' versionName='([^']+)'", badging, re.M)
    abi = re.search(r"^native-code: '(armeabi-v7a|arm64-v8a)'\s*$", badging, re.M)
    if not package or not abi:
        raise ValueError('APK 缺少版號或包含非預期的 ABI')
    return (*package.groups(), abi.group(1))


def make_fixture(directory):
    mp4 = str(directory / 'fixture.mp4')
    capture('ffmpeg', '-nostdin', '-v', 'error', '-f', 'lavfi',
            '-i', 'testsrc2=size=160x90:rate=12', '-t', '5', '-c:v',
            'libx264', '-threads', '1', '-g', '12', '-movflags', '+faststart', mp4)
    capture('ffmpeg', '-nostdin', '-v', 'error', '-i', mp4, '-c', 'copy',
            '-hls_time', '1', '-hls_list_size', '0', str(directory / 'index.m3u8'))


def playback_report(adb, package, port):
    token = secrets.token_hex(8)
    marker = f'WATCHER_APK_SMOKE {token} '
    start = adb('shell', 'am', 'start', '-W', '-n',
                f'{package}/com.duanju.duanju_app.PackageSmokeActivity',
                '--es', 'watcherSmokeToken', token, '--ei', 'watcherSmokePort', str(port))
    if 'Status: ok' not in start:
        raise ValueError(start.strip())
    deadline = time.monotonic() + 100
    while time.monotonic() < deadline:
        logs = adb('logcat', '-d', '-s', 'flutter:I')
        for line in reversed(logs.splitlines()):
            if marker in line:
                return json.loads(line.split(marker, 1)[1])
        time.sleep(2)
    raise ValueError('Android APK 已啟動，但未在時限內回傳播放結果')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('apk', type=Path, nargs='?')
    parser.add_argument('--abi', choices=['armeabi-v7a', 'arm64-v8a'])
    parser.add_argument('--serial', default=os.environ.get('WATCHER_ANDROID_SERIAL'))
    parser.add_argument('--report', type=Path, default=Path('build/android-package-smoke.json'))
    options = parser.parse_args()
    if (options.apk is None) == (options.abi is None):
        parser.error('請指定 APK 路徑或 --abi')
    apk = options.apk
    if options.abi:
        matches = list(Path('dist/android').glob(f'watcher-*-{options.abi}.apk'))
        if len(matches) != 1:
            parser.error('請提供唯一 APK，或直接指定 APK 路徑')
        apk = matches[0]
    prefix = ['adb', '-s', options.serial] if options.serial else ['adb']
    adb = functools.partial(capture, *prefix)
    report = {'ok': False}
    try:
        package, code, version, abi = apk_metadata(apk)
        with apk.open('rb') as artifact:
            checksum = hashlib.file_digest(artifact, 'sha256').hexdigest()
        report.update(package=package, version=version, versionCode=code, abi=abi, sha256=checksum)
        device_abis = adb('shell', 'getprop', 'ro.product.cpu.abilist').strip().split(',')
        if abi not in device_abis:
            raise ValueError(f'測試裝置未回報 APK 所需的 ABI {abi}')
        installed = adb('install', '-r', str(apk.resolve()))
        if 'Success' not in installed:
            raise ValueError(installed.strip())
        report['installed'] = True
        with tempfile.TemporaryDirectory(prefix='watcher-apk-') as temporary:
            make_fixture(Path(temporary))
            handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=temporary)
            with http.server.ThreadingHTTPServer(('127.0.0.1', 0), handler) as server:
                endpoint = f'tcp:{server.server_port}'
                adb('reverse', '--no-rebind', endpoint, endpoint)
                thread = threading.Thread(target=server.serve_forever, daemon=True)
                thread.start()
                try:
                    playback = playback_report(adb, package, server.server_port)
                    report['devicePlayback'] = playback
                    if playback.get('ok') is not True or playback.get('version') != version:
                        raise ValueError(playback.get('error') or 'APK 播放回報的版本不一致')
                    report['ok'] = True
                finally:
                    server.shutdown()
                    thread.join()
                    adb('reverse', '--remove', endpoint)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        report['ok'] = False
        report['error'] = getattr(error, 'stdout', None) or str(error)
    options.report.parent.mkdir(parents=True, exist_ok=True)
    options.report.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(report, ensure_ascii=False))
    return 0 if report['ok'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
