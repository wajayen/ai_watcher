import argparse
import json
import re
import shutil
import subprocess
import time
from pathlib import Path


def battery_values(text):
    return {key: int(value) for key, value in re.findall(r'^\s*(level|voltage|temperature|Charge counter):\s*(-?\d+)\s*$', text, re.M)}


def collect(adb, package):
    def capture(*args):
        result = subprocess.run([*adb, *args], capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=30, check=True)
        return result.stdout[:256 * 1024]
    battery = capture('shell', 'dumpsys', 'battery')
    return {'monotonicSeconds': time.monotonic(), 'battery': battery_values(battery),
            'memory': capture('shell', 'dumpsys', 'meminfo', package),
            'services': capture('shell', 'dumpsys', 'activity', 'services', package),
            'batteryStats': capture('shell', 'dumpsys', 'batterystats', package)}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--serial')
    parser.add_argument('--seconds', type=int, default=60)
    parser.add_argument('--scenario', choices=['idle', 'playback', 'download'], default='idle')
    parser.add_argument('--report', type=Path, default=Path('build/android-resource-profile.json'))
    args = parser.parse_args()
    if not 1 <= args.seconds <= 300:
        parser.error('--seconds must be between 1 and 300')
    report = {'schema': 1, 'available': False, 'scenario': args.scenario, 'powerMeasured': False}
    try:
        executable = shutil.which('adb')
        if not executable:
            raise ValueError('ADB unavailable')
        adb = [executable] + (['-s', args.serial] if args.serial else [])
        subprocess.run([*adb, 'get-state'], check=True, capture_output=True, timeout=15)
        report['available'] = True
        report['before'] = collect(adb, 'com.duanju.duanju_app')
        time.sleep(args.seconds)
        report['after'] = collect(adb, 'com.duanju.duanju_app')
        report['elapsedSeconds'] = report['after']['monotonicSeconds'] - report['before']['monotonicSeconds']
        before, after = report['before']['battery'], report['after']['battery']
        if before.get('Charge counter', 0) > 0 and after.get('Charge counter', 0) > 0:
            report['chargeDeltaMicroAh'] = after['Charge counter'] - before['Charge counter']
        report['note'] = 'Battery counters are observations, not isolated app power consumption.'
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        report['error'] = str(error)
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    print(json.dumps({key: value for key, value in report.items() if key not in {'before', 'after'}}))
    return 0 if report.get('after') else 2


if __name__ == '__main__':
    raise SystemExit(main())
