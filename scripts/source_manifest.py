import fnmatch
import os
from pathlib import Path


SOURCE_DIRECTORIES = {
    '.github', 'lib', 'native', 'android', 'windows', 'ios', 'macos', 'linux',
    'web', 'assets', 'packages', 'scripts', 'test', 'test_driver', 'integration_test',
}
SOURCE_FILES = {
    '.gitattributes', '.gitignore', '.metadata', '.editorconfig',
    'AGENTS.md', 'README.md', 'pubspec.yaml', 'pubspec.lock',
    'analysis_options.yaml', 'l10n.yaml', 'flutter_launcher_icons.yaml',
    'build_apk.bat', 'build_windows.bat', 'bump_version.ps1',
}
EXCLUDED_DIRECTORIES = {
    '.git', '.dart_tool', '.pub-cache', '.gradle', '.cxx', '.kotlin',
    '.idea', '.vscode', '__pycache__', '.pytest_cache', '.mypy_cache',
    '.ruff_cache', '.cache', '.venv', 'venv', 'build', 'dist', 'coverage',
    'node_modules', 'vendor', 'Pods', 'Carthage', 'DerivedData', '.swiftpm', 'xcuserdata',
    '.symlinks', 'ephemeral', 'jniLibs', 'CMakeFiles', 'sdk', 'android-sdk',
    'flutter-sdk', 'ndk', 'toolchains',
}
EXCLUDED_NAMES = {
    '.DS_Store', 'Thumbs.db', 'local.properties', 'key.properties',
    '.packages', 'GeneratedPluginRegistrant.java', 'Generated.xcconfig',
    'flutter_export_environment.sh', 'GeneratedPluginRegistrant.h', 'GeneratedPluginRegistrant.m',
}
EXCLUDED_PATTERNS = (
    '.flutter-plugins*', '*.iml', '*.log', '*.pyc', '*.pyo', '*.class',
    '*.jar', '*.aar', '*.dll', '*.so', '*.dylib', '*.a', '*.o', '*.obj',
    '*.apk', '*.aab', '*.ipa', '*.exe', '*.zip', '*.7z', '*.tar', '*.gz',
    '*.tgz', '*.jks', '*.keystore', '*.p12', '*.pfx', '*.pem', '*.key',
    '*.suo', '*.user', '*.userosscache', '*.sln.docstates', '*.xcframework',
    '*.framework', '*.xcuserstate', '._*',
)
EXCLUDED_PATHS = {
    'android/gradlew', 'android/gradlew.bat',
    'windows/runner/duanju_core.h',
    'windows/flutter/generated_plugin_registrant.cc',
    'windows/flutter/generated_plugin_registrant.h',
    'windows/flutter/generated_plugins.cmake',
}
REQUIRED_FILES = {
    'AGENTS.md', 'README.md', 'pubspec.yaml', 'pubspec.lock', 'lib/main.dart',
    'native/go.mod', 'native/go.sum', 'native/bridge/main.go',
    'android/app/build.gradle.kts', 'android/gradle/wrapper/gradle-wrapper.properties',
    'windows/CMakeLists.txt', 'windows/flutter/CMakeLists.txt',
    '.github/workflows/build.yml', 'scripts/build_native.py',
}


def excluded(relative):
    if any(part in EXCLUDED_DIRECTORIES for part in relative.parts):
        return True
    name = relative.name
    if name in EXCLUDED_NAMES or relative.as_posix() in EXCLUDED_PATHS:
        return True
    if name.startswith('.env') and name not in {'.env.example', '.env.sample', '.env.template'}:
        return True
    if any(fnmatch.fnmatchcase(part.lower(), pattern) for part in relative.parts for pattern in EXCLUDED_PATTERNS):
        return True
    return relative.parts[:2] in {('windows', 'x64'), ('windows', 'x86')}


def source_files(source):
    selected = set()
    for directory, folders, files in os.walk(source, followlinks=False):
        base = Path(directory)
        folders[:] = sorted(
            name for name in folders
            if not (base / name).is_symlink()
            and not excluded((base / name).relative_to(source))
            and (base != source or name in SOURCE_DIRECTORIES)
        )
        for name in sorted(files):
            path = base / name
            relative = path.relative_to(source)
            if path.is_symlink() or not path.is_file() or excluded(relative):
                continue
            if base == source and name not in SOURCE_FILES and not any(
                fnmatch.fnmatchcase(name, pattern)
                for pattern in ('LICENSE', 'LICENSE.*', 'COPYING', 'COPYING.*', 'NOTICE', 'NOTICE.*')
            ):
                continue
            selected.add(relative.as_posix())
    missing = REQUIRED_FILES - selected
    if missing:
        raise ValueError('源码缺少必要文件，未保存版本：' + ', '.join(sorted(missing)))
    return selected
