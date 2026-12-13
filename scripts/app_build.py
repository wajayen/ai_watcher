from __future__ import annotations

import base64
import re
from dataclasses import dataclass
from pathlib import Path


def project_version(root=None):
    manifest = (root or Path(__file__).resolve().parents[1]) / 'pubspec.yaml'
    match = re.search(
        r'^version:[ \t]*(\d+)\.(\d+)\.(\d+)(-[\w.-]+)?(?:\+[\w.-]+)?[ \t]*$',
        manifest.read_text(encoding='utf-8'),
        re.MULTILINE,
    )
    if not match:
        raise ValueError('pubspec.yaml 缺少合法版本号。')
    major, minor, patch = (int(value) for value in match.groups()[:3])
    build_number = major * 1_000_000 + minor * 10_000 + patch
    if build_number <= 0 or build_number >= 2_100_000_000:
        raise ValueError('版本號無法轉換為有效的平台 build number。')
    version = '.'.join(match.groups()[:3]) + (match.group(4) or '')
    return version, build_number


@dataclass(frozen=True)
class BuildVariant:
    all_sources: bool = False
    pinned_version: tuple | None = None
    build_identity: str = ''

    @property
    def name(self):
        return '觀影者'

    @property
    def slug(self):
        return 'watcher'

    @property
    def arguments(self):
        return ['--all-sources'] if self.all_sources else []

    @property
    def flutter_arguments(self):
        version, build_number = self.pinned_version or project_version()
        return [
            '--dart-define=ALL_SOURCES=' + str(self.all_sources).lower(),
            '--dart-define=APP_VERSION=' + version,
            '--dart-define=CORE_BUILD_ID=' + self.build_identity,
            '--build-name=' + version,
            '--build-number=' + str(build_number),
        ]

    @property
    def linker_flags(self):
        version, _ = self.pinned_version or project_version()
        return ('-s -w -X duanjuapp/native/core.buildAllSources=' + str(self.all_sources).lower()
                + ' -X duanjuapp/native/core.buildVersion=' + version
                + ' -X duanjuapp/native/core.buildIdentity=' + self.build_identity)

    @classmethod
    def from_dart_defines(cls, encoded):
        values = {}
        for item in encoded.split(','):
            if not item:
                continue
            key, separator, value = base64.b64decode(item, validate=True).decode('utf-8').partition('=')
            if separator:
                values[key] = value
        return cls(values.get('ALL_SOURCES') == 'true')


def add_variant_argument(parser):
    parser.add_argument('--all-sources', action='store_true',
                        help='构建包含全部站源的观影者')
