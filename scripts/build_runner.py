import json
import os
import re
import shutil
import subprocess
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path

CACHE_ROOTS = {'build/app', '.dart_tool/flutter_build'}


def is_link(path):
    return path.is_symlink() or getattr(path, 'is_junction', lambda: False)()


def safe_cache(root, relative):
    root = Path(root).resolve()
    if relative not in CACHE_ROOTS:
        raise ValueError('Cache path is not allowlisted: ' + relative)
    target = root / relative
    if not target.resolve().is_relative_to(root):
        raise ValueError('Cache escapes workspace')
    current = root
    for part in Path(relative).parts:
        current /= part
        if is_link(current):
            raise ValueError('Cache path contains a link')
    if target.exists() and not target.is_dir():
        raise ValueError('Cache root is not a directory')
    for directory, folders, files in os.walk(target, followlinks=False):
        if any(is_link(Path(directory) / name) for name in folders + files):
            raise ValueError('Cache tree contains a link')
    return target


def diagnose(root, platform, text):
    lower = text.lower()
    if re.search(r'error:|compilation failed|cmake error|unresolved reference|undefined name', lower):
        return 'compile-error', []
    if platform == 'android' and 'output-metadata.json' in lower:
        cache = safe_cache(root, 'build/app')
        for index, file in enumerate(cache.rglob('output-metadata.json')):
            if index >= 1000:
                break
            try:
                if file.stat().st_size > 8 * 1024 * 1024:
                    continue
                json.loads(file.read_text(encoding='utf-8'))
            except (ValueError, UnicodeError):
                return 'corrupt-android-metadata', ['build/app', '.dart_tool/flutter_build']
    if 'invalid depfile:' in lower:
        cache = safe_cache(root, '.dart_tool/flutter_build')
        if cache.is_dir():
            return 'invalid-flutter-depfile', ['.dart_tool/flutter_build']
    if re.search(r'(?:status code|http)[: ]+(429|502|503|504)', lower) and any(marker in lower for marker in ['could not get', 'downloading artifacts', 'could not resolve']):
        return 'transient-artifact-download', []
    return 'unclassified', []


def execute(command, root, environment, log):
    with log.open('w', encoding='utf-8') as stream:
        return subprocess.run(command, cwd=root, env=environment, stdout=stream, stderr=subprocess.STDOUT).returncode


def run_build(command, *, root, environment, platform, executor=execute, sleep=time.sleep):
    root = Path(root).resolve()
    session = datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%S') + '-' + uuid.uuid4().hex[:8]
    directory = root / 'build' / 'build-attempts' / (platform + '-' + session)
    directory.mkdir(parents=True)
    report = {'schema': 1, 'platform': platform, 'attempts': [], 'ok': False}
    manifest = directory / 'attempts.json'
    def save():
        manifest.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    save()
    for attempt in range(1, 3):
        log = directory / f'attempt-{attempt}.log'
        row = {'attempt': attempt, 'log': log.name}
        report['attempts'].append(row)
        print(f'BUILD_ATTEMPT {attempt}: {log}', flush=True)
        try:
            code = executor(command, root, environment, log)
            row['exitCode'] = code
            text = log.read_text(encoding='utf-8', errors='replace') if log.exists() else ''
            print('\n'.join(text.splitlines()[-25:]), flush=True)
            if code == 0:
                report['ok'] = True
                save()
                return
            reason, cleanup = diagnose(root, platform, text)
            row['diagnosis'] = reason
            save()
            if attempt == 2 or reason not in {'corrupt-android-metadata', 'invalid-flutter-depfile', 'transient-artifact-download'}:
                raise subprocess.CalledProcessError(code, command)
            targets = [safe_cache(root, relative) for relative in cleanup]
            row['removedCaches'] = cleanup
            save()
            for target in targets:
                if target.exists():
                    shutil.rmtree(target)
            if reason == 'transient-artifact-download':
                row['retryDelaySeconds'] = 30
                save()
                sleep(30)
        except Exception as error:
            row['error'] = str(error)
            save()
            raise
