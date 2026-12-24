"""修補 rar 外掛的 Gradle 腳本，移除 AGP 9+ 已不需要的 kotlin-android 插件。"""
import glob
import os
import re
import sys
from pathlib import Path


def cache_roots() -> list[Path]:
    candidates = [
        os.environ.get('PUB_CACHE', ''),
        str(Path(os.environ.get('LOCALAPPDATA', '')) / 'Pub' / 'Cache'),
        str(Path(os.environ.get('HOME', '')) / '.pub-cache'),
    ]
    roots = []
    for raw in candidates:
        if not raw.strip():
            continue
        base = Path(raw)
        if base.is_dir():
            roots.append(base)
    return roots


def rar_version(lock_text: str) -> str:
    lines = lock_text.splitlines()
    for index, line in enumerate(lines):
        if line.strip() == 'rar:':
            for follow in lines[index + 1: index + 12]:
                match = re.search(r'version: "([^"]+)"', follow)
                if match:
                    return match.group(1)
    return ''


def patch(version: str) -> bool:
    patched = False
    for root in cache_roots():
        pattern = str(root / 'hosted' / 'pub.dev' / f'rar-{version}' / 'android' / 'build.gradle')
        for target in glob.glob(pattern):
            path = Path(target)
            text = path.read_text(encoding='utf-8').replace('\r\n', '\n')
            updated = text.replace('apply plugin: "kotlin-android"\n', '')
            updated = re.sub(r'\n[ \t]*kotlinOptions \{[^}]*\}\n', '\n', updated)
            if updated != text:
                path.write_text(updated, encoding='utf-8')
                print(f'  已修補：{target}', flush=True)
                patched = True
    return patched


def main() -> int:
    lockfile = Path(__file__).resolve().parents[1] / 'pubspec.lock'
    if not lockfile.is_file():
        print('找不到 pubspec.lock，跳過 rar 外掛修補', flush=True)
        return 0
    version = rar_version(lockfile.read_text(encoding='utf-8'))
    if not version:
        print('pubspec.lock 未聲明 rar 版本，跳過外掛修補', flush=True)
        return 0
    print(f'修補 rar {version} 外掛 Gradle 腳本：{patch(version)}', flush=True)
    return 0


if __name__ == '__main__':
    sys.exit(main())
