import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import subprocess
import urllib.request

VERSION = '16.2.0'
SHA256 = '26788998d615856a915e1eeacb0854fce87bc608fa9a0c16f96bcbfdcf3415c0'
URL = 'https://github.com/niXman/mingw-builds-binaries/releases/download/16.2.0-rt_v14-rev1/x86_64-16.2.0-release-posix-seh-ucrt-rt_v14-rev1.7z'


def digest(file):
    value = hashlib.sha256()
    with Path(file).open('rb') as stream:
        while block := stream.read(1024 * 1024):
            value.update(block)
    return value.hexdigest()


def validate_archive(file):
    if digest(file) != SHA256:
        raise ValueError('MinGW archive SHA-256 mismatch')


def validate_entries(entries):
    if not entries:
        raise ValueError('Empty MinGW archive')
    for entry in entries:
        path = PurePosixPath(entry.replace('\\', '/'))
        if path.is_absolute() or '..' in path.parts or ':' in entry or not path.parts or path.parts[0] != 'mingw64':
            raise ValueError('Unsafe MinGW archive path')


def ensure_toolchain(directory):
    directory = Path(directory).resolve()
    directory.mkdir(parents=True, exist_ok=True)
    archive = directory / 'toolchain.7z'
    if not archive.exists():
        partial = directory / 'toolchain.part'
        with urllib.request.urlopen(URL, timeout=60) as response, partial.open('wb') as stream:
            while block := response.read(1024 * 1024):
                stream.write(block)
        validate_archive(partial)
        partial.replace(archive)
    validate_archive(archive)
    entries = subprocess.check_output(['tar', '-tf', str(archive)], text=True, encoding='utf-8').splitlines()
    validate_entries(entries)
    subprocess.run(['tar', '-xf', str(archive), '-C', str(directory)], check=True)
    binary = directory / 'mingw64' / 'bin' / 'gcc.exe'
    version = subprocess.check_output([str(binary), '-dumpfullversion'], text=True).strip()
    target = subprocess.check_output([str(binary), '-dumpmachine'], text=True).strip()
    if version != VERSION or target != 'x86_64-w64-mingw32':
        raise ValueError('Unexpected MinGW compiler identity')
    metadata = {'version': version, 'target': target, 'archiveSha256': SHA256, 'compilerSha256': digest(binary)}
    (directory / 'verified.json').write_text(json.dumps(metadata, indent=2), encoding='utf-8')
    return binary, metadata


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--directory', type=Path, default=Path(os.environ.get('RUNNER_TEMP', 'build/tools')) / 'watcher-mingw-16.2.0')
    options = parser.parse_args()
    binary, metadata = ensure_toolchain(options.directory)
    if os.environ.get('GITHUB_PATH'):
        with open(os.environ['GITHUB_PATH'], 'a', encoding='utf-8') as stream:
            stream.write(str(binary.parent) + '\n')
    if os.environ.get('GITHUB_ENV'):
        with open(os.environ['GITHUB_ENV'], 'a', encoding='utf-8') as stream:
            stream.write('CC=' + binary.as_posix() + '\n')
    print(json.dumps(metadata))


if __name__ == '__main__':
    main()
