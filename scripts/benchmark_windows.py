import argparse
import hashlib
import json
import math
import statistics
import subprocess
import sys
import time
from pathlib import Path

from app_build import project_version


def summarize(samples):
    keys = set.intersection(*(set(sample) for sample in samples)) if samples else set()
    output = {}
    for key in sorted(keys):
        values = sorted(sample[key] for sample in samples)
        if not values or any(not isinstance(v, (int, float)) or not math.isfinite(v) or v < 0 for v in values):
            raise ValueError('Invalid metric: ' + key)
        output[key] = {'samples': values, 'p50': statistics.median(values), 'p95': values[math.ceil(len(values) * .95) - 1]}
    return output


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--runs', type=int, default=3)
    parser.add_argument('--report', type=Path, default=Path('build/windows-benchmark.json'))
    args = parser.parse_args()
    if not 2 <= args.runs <= 20:
        parser.error('--runs must be between 2 and 20')
    root = Path(__file__).resolve().parents[1]
    version, _ = project_version(root)
    package = root / 'dist/windows' / f'watcher-{version}-windows-x64.zip'
    checksum = hashlib.file_digest(package.open('rb'), 'sha256').hexdigest()
    samples = []
    for index in range(args.runs):
        started = time.perf_counter()
        result = subprocess.run([sys.executable, 'scripts/smoke_windows.py', '--all-sources'], cwd=root, capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=360)
        log = root / 'build' / f'benchmark-{version}-{index + 1}.log'
        log.write_text(result.stdout + result.stderr, encoding='utf-8')
        if result.returncode:
            raise RuntimeError('Playback benchmark failed: ' + str(log))
        evidence = json.loads((root / 'build/windows-package-smoke.json').read_text())
        if not evidence.get('ok') or not evidence.get('timingsMs'):
            raise ValueError('Package does not provide playback metrics')
        samples.append({**evidence['timingsMs'], **{key + 'Bytes': value for key, value in evidence['memoryBytes'].items()}, 'fullSmokeMs': (time.perf_counter() - started) * 1000})
    if hashlib.file_digest(package.open('rb'), 'sha256').hexdigest() != checksum:
        raise ValueError('Package changed during benchmark')
    report = {'schema': 1, 'version': version, 'sha256': checksum, 'runs': args.runs, 'fixture': 'synthetic-160x90-12fps', 'metrics': summarize(samples)}
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(report))


if __name__ == '__main__':
    main()
