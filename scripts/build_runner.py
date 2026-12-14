import json
import os
import re
import shutil
import signal
import stat
import subprocess
import sys
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path

CACHE_ROOTS = {'build/app', '.dart_tool/flutter_build'}
COMPILE_ERROR = re.compile(r'undefined name|undefined identifier|unresolved reference|compilation failed|cmake error|syntax error|type mismatch|fatal error:|error C[0-9]{4}|(?m:^.*\.(?:dart|kt|java|cpp|cc|c|h):[0-9]+(?::[0-9]+)?:\s*error:)', re.I)


class BuildAttemptTimeout(TimeoutError):
    pass


def console(text):
    try:
        print(text, flush=True)
    except UnicodeEncodeError:
        encoding = getattr(sys.stdout, 'encoding', None) or 'ascii'
        try:
            print(text.encode(encoding, errors='backslashreplace').decode(encoding), flush=True)
        except (OSError, UnicodeError):
            pass
    except OSError:
        pass


def atomic_report(target, report):
    temporary = target.with_name(target.name + '.' + uuid.uuid4().hex + '.writing')
    try:
        with temporary.open('x', encoding='utf-8', newline='\n') as stream:
            stream.write(json.dumps(report, ensure_ascii=True, indent=2) + '\n')
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, target)
    finally:
        temporary.unlink(missing_ok=True)


def is_link(path):
    if path.is_symlink() or getattr(path, 'is_junction', lambda: False)():
        return True
    try:
        return bool(getattr(path.lstat(), 'st_file_attributes', 0) & getattr(stat, 'FILE_ATTRIBUTE_REPARSE_POINT', 0))
    except FileNotFoundError:
        return False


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
    if COMPILE_ERROR.search(text):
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
    if re.search(r'(?:status code|http)[: ]+(429|502|503|504)\b', lower) and any(marker in lower for marker in ['could not get', 'downloading artifacts', 'could not resolve']):
        return 'transient-artifact-download', []
    return 'unclassified', []


def stop_process_tree(process):
    if process.poll() is not None:
        return
    if os.name == 'nt':
        try:
            subprocess.run(['taskkill.exe', '/PID', str(process.pid), '/T', '/F'], stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT, timeout=10, check=False)
        except (OSError, subprocess.TimeoutExpired):
            process.kill()
    else:
        try:
            os.killpg(process.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        if os.name == 'nt':
            process.kill()
        else:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        process.wait(timeout=5)


def execute(command, root, environment, log, *, timeout_seconds, on_start):
    flags = subprocess.CREATE_NEW_PROCESS_GROUP if os.name == 'nt' else 0
    with log.open('w', encoding='utf-8') as stream:
        process = subprocess.Popen(command, cwd=root, env=environment, stdout=stream, stderr=subprocess.STDOUT, creationflags=flags, start_new_session=os.name != 'nt')
        try:
            on_start(process.pid)
            try:
                return process.wait(timeout=timeout_seconds)
            except subprocess.TimeoutExpired as error:
                raise BuildAttemptTimeout(f'Build exceeded {timeout_seconds} seconds') from error
        except BaseException:
            stop_process_tree(process)
            raise


def log_tail(log):
    if not log.is_file():
        return ''
    with log.open('rb') as stream:
        stream.seek(max(0, log.stat().st_size - 2 * 1024 * 1024))
        return stream.read().decode('utf-8', errors='replace')


def run_build(command, *, root, environment, platform, executor=None, sleep=time.sleep, timeout_seconds=1800):
    if timeout_seconds <= 0:
        raise ValueError('Build timeout must be positive')
    root = Path(root).resolve()
    session = datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%S') + '-' + uuid.uuid4().hex[:8]
    directory = root / 'build' / 'build-attempts' / (platform + '-' + session)
    directory.mkdir(parents=True)
    report = {'schema': 2, 'platform': platform, 'command': [str(value) for value in command], 'timeoutSeconds': timeout_seconds, 'attempts': [], 'ok': False, 'state': 'starting'}
    try:
        context = json.loads(environment.get('WATCHER_BUILD_CONTEXT', '{}'))
        report['source'] = {key: context[key] for key in ['version', 'buildNumber', 'sourceCommit', 'sourceDigest', 'allSources'] if key in context}
    except (ValueError, TypeError):
        report['source'] = {}
    manifest = directory / 'attempts.json'
    def save():
        atomic_report(manifest, report)
    save()
    for attempt in range(1, 3):
        log = directory / f'attempt-{attempt}.log'
        started = time.monotonic()
        row = {'attempt': attempt, 'log': log.name, 'state': 'starting', 'startedAt': datetime.now(timezone.utc).isoformat(), 'pid': None}
        report['attempts'].append(row)
        report['state'] = 'starting'
        save()
        console(f'BUILD_ATTEMPT {attempt}: {log}')
        def running(pid):
            row['pid'] = pid
            row['state'] = report['state'] = 'running'
            save()
        try:
            code = executor(command, root, environment, log) if executor is not None else execute(command, root, environment, log, timeout_seconds=timeout_seconds, on_start=running)
            if not isinstance(code, int):
                raise ValueError('Build process did not return an exit code')
            row.update(exitCode=code, endedAt=datetime.now(timezone.utc).isoformat(), durationMs=round((time.monotonic() - started) * 1000))
            text = log_tail(log)
            row['state'] = report['state'] = 'completed' if code == 0 else 'failed'
            if code == 0:
                report['ok'] = True
                save()
                console('\n'.join(line[-2000:] for line in text.splitlines()[-25:])[-16000:])
                return
            reason, cleanup = diagnose(root, platform, text)
            row['diagnosis'] = reason
            save()
            console('\n'.join(line[-2000:] for line in text.splitlines()[-25:])[-16000:])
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
                report['state'] = 'retry_wait'
                save()
                sleep(30)
        except BaseException as error:
            row['state'] = report['state'] = 'timed_out' if isinstance(error, BuildAttemptTimeout) else 'interrupted' if isinstance(error, KeyboardInterrupt) else 'failed'
            row.update(error=f'{type(error).__name__}: {error}', endedAt=datetime.now(timezone.utc).isoformat(), durationMs=round((time.monotonic() - started) * 1000))
            report['ok'] = False
            try:
                save()
            except OSError:
                console('Build report could not be saved: ' + str(manifest))
            raise
