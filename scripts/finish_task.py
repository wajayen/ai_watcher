import argparse
import datetime
import os
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

from format_source import format_sources
from app_build import project_version
from source_manifest import source_files


@dataclass(frozen=True)
class TaskSnapshot:
    commit: str
    tag: str
    created_commit: bool


def git(repository, *arguments, allowed=(0,)):
    result = subprocess.run(['git', '-C', str(repository), *arguments],
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, encoding='utf-8',
                            env=dict(os.environ))
    if result.returncode not in allowed:
        raise ValueError(result.stderr.strip() or result.stdout.strip() or 'Git 操作失败')
    return result


def tag_exists(repository, tag):
    return git(repository, 'show-ref', '--verify', '--quiet', 'refs/tags/' + tag,
               allowed=(0, 1)).returncode == 0


def finish_task(source, message, tag=None):
    source = source.resolve()
    selected = source_files(source)
    if not message.strip():
        raise ValueError('请填写本次完成的变更说明')
    repository = Path(git(source, 'rev-parse', '--show-toplevel').stdout.strip()).resolve()
    if repository != source:
        raise ValueError('ai_watcher 必須是 Git 倉庫根目錄')
    for name in ('MERGE_HEAD', 'CHERRY_PICK_HEAD', 'REVERT_HEAD', 'rebase-merge', 'rebase-apply'):
        pending = Path(git(source, 'rev-parse', '--git-path', name).stdout.strip())
        if not pending.is_absolute():
            pending = source / pending
        if pending.exists():
            raise ValueError('Git 正在合并或变基，请完成该操作后再保存版本')
    if git(source, 'symbolic-ref', '--quiet', 'HEAD', allowed=(0, 1)).returncode:
        raise ValueError('请在开发分支上保存版本，当前处于 detached HEAD 状态')
    version, _ = project_version(source)
    base_tag = tag or 'v' + version
    git(source, 'check-ref-format', 'refs/tags/' + base_tag)
    if tag and tag_exists(source, tag):
        raise ValueError('tag 已存在，不会覆盖：' + tag)
    names = sorted(selected)
    tracked = set(git(source, 'ls-files', '-z').stdout.strip('\x00').split('\x00')) - {''}
    removed = sorted(tracked - set(names))
    for offset in range(0, len(removed), 100):
        git(source, 'rm', '--cached', '--force', '--ignore-unmatch', '--', *removed[offset:offset + 100])
    for offset in range(0, len(names), 100):
        git(source, 'add', '--force', '--', *names[offset:offset + 100])
    staged = set(git(source, 'ls-files', '-z').stdout.strip('\x00').split('\x00')) - {''}
    if staged != set(names):
        raise ValueError('Git 暂存区不符合纯源码清单，未创建提交')
    changes = git(source, 'diff', '--cached', '--quiet', allowed=(0, 1)).returncode == 1
    if changes:
        git(source, 'commit', '-m', message)
    commit = git(source, 'rev-parse', 'HEAD').stdout.strip()
    git(source, 'diff', '--quiet', 'HEAD')
    chosen = base_tag
    if tag_exists(source, chosen):
        previous = git(source, 'rev-parse', chosen + '^{commit}').stdout.strip()
        if previous == commit:
            return TaskSnapshot(commit, chosen, changes)
        timestamp = datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%d-%H%M%S')
        chosen = base_tag + '-task-' + timestamp
        suffix = 2
        while tag_exists(source, chosen):
            chosen = base_tag + '-task-' + timestamp + '-' + str(suffix)
            suffix += 1
    git(source, 'tag', '-a', chosen, '-m', message + '\n\n版本：' + version)
    if git(source, 'rev-parse', chosen + '^{commit}').stdout.strip() != commit:
        raise ValueError('tag 未指向本次提交')
    return TaskSnapshot(commit, chosen, changes)


def main():
    source = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description='在 ai_watcher 建立本地源码提交和恢復 tag，不同步其他目錄或推送遠端。')
    parser.add_argument('--message', required=True, help='本次实际完成的变更')
    parser.add_argument('--tag', help='指定 tag；已存在时拒绝覆盖')
    options = parser.parse_args()
    try:
        format_sources(source)
        result = finish_task(source, options.message, options.tag)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(str(error), file=sys.stderr)
        return 1
    def _u(msg):
        sys.stdout.buffer.write(msg.encode('utf-8', 'replace') + b'\n')
    _u('已保存恢复版本：' + result.tag)
    _u('提交：' + result.commit)
    _u('源码目錄：' + str(source.resolve()))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
