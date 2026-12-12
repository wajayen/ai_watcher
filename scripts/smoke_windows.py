import argparse
import json
import os
import platform
import subprocess
import tempfile
import zipfile
from pathlib import Path

from app_build import BuildVariant, add_variant_argument, project_version

root = Path(__file__).resolve().parents[1]


def player_environment(directory):
    windows = Path(os.environ.get('SystemRoot', 'C:\\Windows'))
    return {**os.environ, 'PATH': os.pathsep.join([str(Path(directory).resolve()), str(windows / 'System32'), str(windows)])}


def main():
    parser = argparse.ArgumentParser()
    add_variant_argument(parser)
    variant = BuildVariant(parser.parse_args().all_sources)
    if platform.system() != 'Windows':
        raise SystemExit('此检查需要 Windows。')
    version, _ = project_version(root)
    package = root / 'dist' / 'windows' / f'{variant.slug}-{version}-windows-x64.zip'
    with tempfile.TemporaryDirectory(prefix='watcher-smoke-') as temporary:
        directory = Path(temporary)
        with zipfile.ZipFile(package) as archive:
            archive.extractall(directory)
        fixture = directory / 'media'
        fixture.mkdir()
        media = fixture / 'fixture.mp4'
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'lavfi',
                        '-i', 'testsrc2=size=160x90:rate=12', '-t', '3',
                        '-c:v', 'libx264', '-threads', '1', '-g', '12', str(media)], check=True)
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', str(media),
                        '-c', 'copy', '-hls_time', '1', '-hls_list_size', '0',
                        str(fixture / 'index.m3u8')], check=True)
        report = directory / 'result.json'
        player = subprocess.run([str(directory / (variant.slug + '.exe')), '--package-smoke', str(report), str(media)],
                                cwd=directory, env=player_environment(directory), timeout=90)
        evidence = json.loads(report.read_text(encoding='utf-8')) if report.is_file() else {}
        if player.returncode != 0 or evidence.get('ok') is not True:
            raise SystemExit(f"Windows 包启动验收未通过（{player.returncode}）：{evidence.get('error', '未產生驗證報告')}")
        subprocess.run(
            ['go', 'test', './core', '-run', '^TestDirectVideoPlaybackPipeline$', '-count=1', '-v'],
            cwd=root / 'native',
            env={**os.environ, 'WATCHER_STREAM_SMOKE_FIXTURE': str(fixture),
                 'WATCHER_STREAM_SMOKE_EXE': str(directory / (variant.slug + '.exe')),
                 'WATCHER_STREAM_SMOKE_PATH': player_environment(directory)['PATH']},
            check=True, timeout=180,
        )
        evidence['syntheticStreamPlayback'] = ['hls', 'mp4-seek']
        output = root / 'build' / 'windows-package-smoke.json'
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(json.dumps(evidence, indent=2) + '\n')
        print(json.dumps(evidence))


if __name__ == '__main__':
    main()
