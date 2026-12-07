import argparse
import hashlib
import json
import shutil
import subprocess
import zipfile
from pathlib import Path

from app_build import BuildVariant, add_variant_argument, project_version
from artifact_metadata import ANDROID_ABI_OFFSETS, apk_metadata, windows_version

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--platform', choices=['android', 'windows'], required=True)
parser.add_argument('--abi', action='append', choices=['armeabi-v7a', 'arm64-v8a'])
add_variant_argument(parser)
options = parser.parse_args()
variant = BuildVariant(options.all_sources)
version, build_number = project_version(root)
output = root / 'dist' / options.platform
output.mkdir(parents=True, exist_ok=True)
artifacts = {}

if options.platform == 'android':
    abis = options.abi or ['armeabi-v7a', 'arm64-v8a']
    verified = {}
    for abi in abis:
        source = root / 'build' / 'app' / 'outputs' / 'flutter-apk' / f'app-{abi}-release.apk'
        if not source.is_file():
            raise SystemExit('缺少 APK：' + str(source))
        package, code, apk_version, actual_abi = apk_metadata(source)
        if (apk_version, int(code), actual_abi) != (version, build_number + ANDROID_ABI_OFFSETS[abi], abi):
            raise SystemExit(f'APK 版本或 ABI 不符：{source.name} {apk_version}+{code} {actual_abi}')
        with zipfile.ZipFile(source) as archive:
            names = set(archive.namelist())
            required = [f'lib/{abi}/{library}' for library in
                        ['libduanju_core.so', 'libflutter.so', 'libapp.so', 'libmpv.so', 'libffmpegkit.so']]
            missing = set(required) - names
            if missing:
                raise SystemExit('APK 缺少原生库：' + ', '.join(sorted(missing)))
        abi_suffix = f'-{abi}' if len(abis) > 1 else ''
        target = output / f'{variant.slug}-{version}{abi_suffix}.apk'
        verified[target] = (source, {'package': package, 'versionCode': int(code), 'abi': abi})
    for target, (source, metadata) in verified.items():
        shutil.copy2(source, target)
        artifacts[target] = metadata
else:
    bundle = root / 'build' / 'windows' / 'x64' / 'runner' / 'Release'
    required = ['watcher.exe', 'duanju_core.dll', 'flutter_windows.dll', 'libffmpegkit.dll',
                'libmpv-2.dll', 'msvcp140.dll', 'vcruntime140.dll',
                'data/icudtl.dat', 'data/app.so']
    missing = [name for name in required if not (bundle / name).is_file()]
    if missing:
        raise SystemExit('Windows 安装包缺少文件：' + ', '.join(missing))
    internal_version = windows_version(bundle / 'watcher.exe')
    if internal_version != f'{version}+{build_number}':
        raise SystemExit(f'Windows 執行檔版本不符：{internal_version}')
    target = output / f'{variant.slug}-{version}-windows-x64.zip'
    with zipfile.ZipFile(target, 'w', zipfile.ZIP_DEFLATED) as archive:
        for source in sorted(bundle.rglob('*')):
            if source.is_file():
                relative = source.relative_to(bundle).as_posix()
                if relative == 'watcher.exe':
                    relative = variant.slug + '.exe'
                archive.write(source, relative)
    executable = output / f'{variant.slug}-{version}-windows-x64.exe'
    shutil.copy2(bundle / 'watcher.exe', executable)
    artifacts[executable] = {'abi': 'x64', 'productVersion': internal_version}
    artifacts[target] = artifacts[executable].copy()

checksums = []
for artifact, details in sorted(artifacts.items()):
    digest = hashlib.sha256()
    with artifact.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    details.update(name=artifact.name, sha256=digest.hexdigest())
    checksums.append(f'{details["sha256"]}  {artifact.name}')
    print(artifact)
(output / 'SHA256SUMS.txt').write_text('\n'.join(checksums) + '\n', encoding='ascii')

source_commit = None
base_commit = None
try:
    base_commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip()
    if not subprocess.check_output(['git', 'status', '--porcelain'], cwd=root, text=True).strip():
        source_commit = base_commit
except (OSError, subprocess.CalledProcessError):
    pass
report = root / 'build' / f'release-{options.platform}.json'
report.write_text(json.dumps({
    'platform': options.platform,
    'version': version,
    'buildNumber': build_number,
    'allSources': options.all_sources,
    'sourceCommit': source_commit,
    'baseCommit': base_commit,
    'packageMetadataVerified': True,
    'artifacts': list(artifacts.values()),
}, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
print(report)
