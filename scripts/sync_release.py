#!/usr/bin/env python3
"""版本同步自動化：尾數 0／5 時自動建立 GitHub Release，上傳兩支 APK 與 Windows 完整 zip。"""
import argparse
import json
import re
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
API = 'https://api.github.com/repos/wajayen/ai_watcher'
UPLOAD = 'https://uploads.github.com/repos/wajayen/ai_watcher/releases'


def read_version(text: str):
    match = re.search(r'^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$', text, re.M)
    if not match:
        raise ValueError('pubspec.yaml 找不到 version 欄位')
    return int(match.group(1)), int(match.group(2)), int(match.group(3)), match.group(3), int(match.group(4))


def should_sync(patch: int) -> bool:
    return patch % 10 in (0, 5)


def github_token() -> str:
    proc = subprocess.run(
        ['git', 'credential', 'fill'],
        input=b'protocol=https\nhost=github.com\n',
        capture_output=True, cwd=ROOT)
    if proc.returncode != 0:
        raise RuntimeError('git credential fill 失敗')
    for line in proc.stdout.decode().splitlines():
        if line.startswith('password='):
            return line.split('=', 1)[1]
    raise RuntimeError('git credential 未回傳 password')


def api_call(url, method='GET', token=None, body=None, headers=None):
    hdr = {'Accept': 'application/vnd.github+json'}
    if token:
        hdr['Authorization'] = 'Bearer ' + token
    if headers:
        hdr.update(headers)
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(API + url, data=data, method=method, headers=hdr)
    with urllib.request.urlopen(req) as resp:
        return json.loads(resp.read().decode())


def upload_asset(upload_base, rid, name, blob, token):
    req = urllib.request.Request(
        f'{UPLOAD}/{rid}/assets?name={name}',
        data=blob, method='POST',
        headers={'Authorization': 'Bearer ' + token,
                 'Content-Type': 'application/octet-stream'})
    with urllib.request.urlopen(req) as resp:
        return json.loads(resp.read().decode())


def sync(version_text, dry_run=False):
    major, minor, patch, patch_raw, _ = read_version((ROOT / 'pubspec.yaml').read_text(encoding='utf-8'))
    if not should_sync(patch):
        print(f'0.{minor}.{patch_raw} 尾數非 0／5，跳過 Release 同步')
        return False
    tag = f'v0.{minor}.{patch_raw}'
    token = None if dry_run else github_token()
    releases = api_call('/releases', token=token) if not dry_run else []
    existing = next((r for r in releases if r['tag_name'] == tag), None)
    subject = subprocess.run(
        ['git', 'log', '-1', '--format=%s', tag], capture_output=True, cwd=ROOT).stdout.decode().strip()
    body = f'0.{minor}.{patch_raw} 自動同步：{subject}'
    if dry_run:
        print(f'DRY-RUN {tag}: 建立 Release 並上傳 3 個附件（{body}）')
        return True
    if existing:
        rid = existing['id']
        api_call(f'/releases/{rid}', 'PATCH', token=token,
                 body={'name': f'AI Watcher 0.{minor}.{patch_raw}', 'body': body})
    else:
        rid = api_call('/releases', 'POST', token=token, body={
            'tag_name': tag, 'name': f'AI Watcher 0.{minor}.{patch_raw}', 'body': body})['id']
    assets = {a['name']: a['id'] for a in api_call(f'/releases/{rid}/assets', token=token)}
    files = [
        ROOT / 'dist' / 'android' / f'watcher-0.{minor}.{patch_raw}-arm64-v8a.apk',
        ROOT / 'dist' / 'android' / f'watcher-0.{minor}.{patch_raw}-armeabi-v7a.apk',
        ROOT / 'dist' / 'windows' / f'watcher-0.{minor}.{patch_raw}-windows-x64.zip',
    ]
    for path in files:
        if not path.exists():
            raise FileNotFoundError(path)
        name = path.name
        if name in assets:
            try:
                api_call(f'/releases/{rid}/assets/{assets[name]}', 'DELETE', token=token)
            except urllib.error.HTTPError as exc:
                if exc.code != 404:
                    raise
        uploaded = upload_asset(UPLOAD, rid, name, path.read_bytes(), token)
        print('uploaded', uploaded['name'], uploaded['size'])
    print(f'Release {tag} 同步完成：id={rid}')
    return True


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--dry-run', action='store_true')
    args = parser.parse_args()
    sync(None, dry_run=args.dry_run)


if __name__ == '__main__':
    sys.exit(0 if main() is None else 1)
