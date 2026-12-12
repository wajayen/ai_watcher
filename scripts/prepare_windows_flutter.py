import argparse
import os
from pathlib import Path, PurePosixPath
import shlex
import sys
import zipfile


def extract_archive(archive, destination, overwrite=False):
    destination = Path(destination)
    with zipfile.ZipFile(archive) as source:
        for entry in source.infolist():
            relative = PurePosixPath(entry.filename.replace('\\', '/'))
            if relative.is_absolute() or '..' in relative.parts or ':' in entry.filename:
                raise ValueError('Unsafe Flutter archive path')
            if not overwrite and (destination / entry.filename).is_file():
                raise FileExistsError(entry.filename)
        source.extractall(destination)


def prepare_tools(directory):
    directory = Path(directory).resolve()
    directory.mkdir(parents=True, exist_ok=True)
    wrapper = directory / 'unzip'
    python = shlex.quote(Path(sys.executable).as_posix())
    script = shlex.quote(Path(__file__).resolve().as_posix())
    wrapper.write_text(f'#!/usr/bin/env bash\nexec {python} {script} "$@"\n', encoding='utf-8', newline='\n')
    wrapper.chmod(0o755)
    return directory


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('-q', action='store_true')
    parser.add_argument('-o', action='store_true')
    parser.add_argument('-d', type=Path, default=Path('.'))
    parser.add_argument('archive', nargs='?', type=Path)
    parser.add_argument('--directory', type=Path, default=Path(os.environ.get('RUNNER_TEMP', 'build/tools')) / 'watcher-flutter-tools')
    options = parser.parse_args()
    if options.archive:
        extract_archive(options.archive, options.d, options.o)
    else:
        directory = prepare_tools(options.directory)
        if os.environ.get('GITHUB_PATH'):
            with open(os.environ['GITHUB_PATH'], 'a', encoding='utf-8') as stream:
                stream.write(str(directory) + '\n')
        print(directory)


if __name__ == '__main__':
    main()
