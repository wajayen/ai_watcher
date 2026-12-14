import argparse
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path


def test_count(output, kind):
    count = 0
    for line in output.splitlines():
        try:
            row = json.loads(line)
        except ValueError:
            continue
        if kind == 'go' and row.get('Action') == 'pass' and row.get('Test'):
            count += 1
        if kind == 'flutter' and row.get('type') == 'testDone' and row.get('result') == 'success' and not row.get('skipped') and not row.get('hidden'):
            count += 1
    return count


def run_case(root, name, command, cwd, kind):
    log = root / 'build' / ('matrix-' + name + '.log')
    try:
        result = subprocess.run(command, cwd=cwd, capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=300)
        log.write_text(result.stdout + result.stderr, encoding='utf-8')
        count = test_count(result.stdout, kind)
        return {'case': name, 'status': 'passed' if result.returncode == 0 and count > 0 else 'failed', 'tests': count, 'log': str(log.relative_to(root))}
    except (OSError, subprocess.SubprocessError) as error:
        log.write_text(str(error), encoding='utf-8')
        return {'case': name, 'status': 'failed', 'log': str(log.relative_to(root))}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--report', type=Path, default=Path('build/platform-fault-matrix.json'))
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    (root / 'build').mkdir(exist_ok=True)
    go = shutil.which('go') or 'go'
    flutter = shutil.which('flutter') or 'flutter'
    cases = [run_case(root, 'paired-native-tls', [go, 'test', '-race', '-json', './core', '-run', 'Test(LANFaultMatrix|LANReceiverRestart|EncryptedMedia|Description|LANMediaIdle|LANMediaRead)', '-count=1'], root / 'native', 'go'),
             run_case(root, 'controller-tv-recovery', [flutter, 'test', '--no-pub', '--dart-define=DISABLE_REMOTE_IMAGES=true', '--dart-define=ALL_SOURCES=true', '--reporter', 'json', 'test/lan_network_recovery_test.dart', 'test/lan_network_policy_test.dart', 'test/lan_lookup_transport_cancel_test.dart', 'test/lan_async_transfer_test.dart', 'test/television_player_test.dart', 'test/television_long_episodes_test.dart'], root, 'flutter')]
    adb = shutil.which('adb')
    devices = []
    if adb:
        result = subprocess.run([adb, 'devices'], capture_output=True, text=True, timeout=20)
        devices = [line.split()[0] for line in result.stdout.splitlines()[1:] if line.endswith('\tdevice')]
    for name, requirement in [
        ('android-background-stream', 'Pair Android and Windows, start LAN playback, switch Home for 5 minutes, verify continuing stream and seek.'),
        ('wifi-ip-change', 'On paired devices change Wi-Fi or IP, verify discovery recovery, unchanged identity and bounded retry.'),
        ('sleep-wake', 'Suspend and resume Windows with paired Android, verify reconnect and playback without duplicate leases.'),
        ('process-restart', 'Restart each physical peer, revalidate media catalog and resume verified transfer.'),
        ('android-tv-remote', 'On Android TV use only remote keys to select episode, seek and recover focus after error.')]:
        cases.append({'case': name, 'status': 'not_run', 'requirement': requirement, 'reason': 'Requires physical paired-device validation; synthetic tests are reported separately.'})
    report = {'schema': 1, 'platform': sys.platform, 'adbDevices': devices, 'cases': cases, 'automatedPassed': all(row['status'] == 'passed' for row in cases[:2]), 'physicalComplete': False}
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(report))
    return 1 if any(row['status'] == 'failed' for row in cases) else 0


if __name__ == '__main__':
    raise SystemExit(main())
