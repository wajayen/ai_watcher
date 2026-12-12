import hashlib
import json
import subprocess
from pathlib import Path

from app_build import project_version
from source_manifest import source_files

CONTEXT_KEY = 'WATCHER_BUILD_CONTEXT'
TEXT_SOURCE_SUFFIXES = {
    '.bat', '.c', '.cc', '.cmake', '.cpp', '.dart', '.go', '.gradle', '.h', '.in',
    '.json', '.kt', '.kts', '.lock', '.m', '.manifest', '.md', '.mm', '.mod',
    '.pbxproj', '.plist', '.podspec', '.properties', '.ps1', '.py', '.rc', '.sh',
    '.storyboard', '.sum', '.swift', '.toml', '.txt', '.xcconfig', '.xcscheme',
    '.xcsettings', '.xcworkspacedata', '.xml', '.yaml', '.yml',
}
TEXT_SOURCE_NAMES = {
    '.metadata', '.gitignore', '.gitattributes', '.editorconfig',
    'LICENSE', 'COPYING', 'NOTICE', 'Podfile',
}


def source_digest(root):
    digest = hashlib.sha256()
    for name in sorted(source_files(root)):
        digest.update(name.encode('utf-8') + b'\0')
        data = (root / name).read_bytes()
        if Path(name).suffix in TEXT_SOURCE_SUFFIXES or Path(name).name in TEXT_SOURCE_NAMES:
            data = data.replace(b'\r\n', b'\n')
        digest.update(hashlib.sha256(data).digest())
    return digest.hexdigest()


def capture_build(root, all_sources):
    version, number = project_version(root)
    commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip()
    dirty = bool(subprocess.check_output(['git', 'status', '--porcelain'], cwd=root, text=True).strip())
    return {
        'version': version, 'buildNumber': number, 'allSources': all_sources,
        'baseCommit': commit, 'sourceCommit': None if dirty else commit,
        'sourceDigest': source_digest(root),
    }


def validate_build(root, environment, all_sources):
    raw = environment.get(CONTEXT_KEY)
    if raw is None:
        raise ValueError('缺少固定建置資訊，請由 build_android.py 或 build_windows.py 建置')
    context = json.loads(raw)
    current = capture_build(root, all_sources)
    for key in ('version', 'buildNumber', 'allSources', 'baseCommit', 'sourceDigest'):
        if context[key] != current[key]:
            raise ValueError(f'編譯期間來源已變更：{key}，請重新建置')
    return context

