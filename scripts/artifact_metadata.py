import ctypes
import os
import re
import shutil
import subprocess
from ctypes import wintypes
from pathlib import Path


ANDROID_ABI_OFFSETS = {'armeabi-v7a': 1000, 'arm64-v8a': 2000}


def find_aapt():
    executable = 'aapt.exe' if os.name == 'nt' else 'aapt'
    sdk = os.environ.get('ANDROID_HOME') or os.environ.get('ANDROID_SDK_ROOT')
    if sdk:
        candidates = list(Path(sdk).glob(f'build-tools/*/{executable}'))
        if candidates:
            return str(max(candidates, key=lambda p: tuple(map(int, re.findall(r'\d+', p.parent.name)))))
    found = shutil.which('aapt')
    if found:
        return found
    raise ValueError('找不到 Android SDK 的 aapt')


def apk_metadata(apk):
    badging = subprocess.run(
        [find_aapt(), 'dump', 'badging', str(apk)], check=True, capture_output=True,
        encoding='utf-8', errors='replace', timeout=60,
    ).stdout
    package = re.search(r"^package: name='([\w.]+)' versionCode='(\d+)' versionName='([^']+)'", badging, re.M)
    abi = re.search(r"^native-code: '(armeabi-v7a|arm64-v8a)'\s*$", badging, re.M)
    if not package or not abi:
        raise ValueError('APK 缺少版號或包含非預期的 ABI')
    return (*package.groups(), abi.group(1))


def windows_version(executable):
    api = ctypes.WinDLL('version', use_last_error=True)
    api.GetFileVersionInfoSizeW.argtypes = (wintypes.LPCWSTR, ctypes.POINTER(wintypes.DWORD))
    api.GetFileVersionInfoSizeW.restype = wintypes.DWORD
    api.GetFileVersionInfoW.argtypes = (wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.LPVOID)
    api.GetFileVersionInfoW.restype = wintypes.BOOL
    api.VerQueryValueW.argtypes = (wintypes.LPCVOID, wintypes.LPCWSTR, ctypes.POINTER(ctypes.c_void_p), ctypes.POINTER(wintypes.UINT))
    api.VerQueryValueW.restype = wintypes.BOOL
    size = api.GetFileVersionInfoSizeW(str(executable), None)
    if not size:
        raise ValueError(f'Windows 執行檔缺少版本資訊：{executable.name}')
    buffer = ctypes.create_string_buffer(size)
    pointer, length = ctypes.c_void_p(), wintypes.UINT()
    if not api.GetFileVersionInfoW(str(executable), 0, size, buffer) or not api.VerQueryValueW(
        buffer, r'\StringFileInfo\040904e4\ProductVersion', ctypes.byref(pointer), ctypes.byref(length),
    ) or not length.value:
        raise ValueError(f'無法讀取 Windows 執行檔版本：{executable.name}')
    return ctypes.wstring_at(pointer, length.value).rstrip('\0')
