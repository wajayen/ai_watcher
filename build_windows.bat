@echo off
setlocal

set "ROOT=%~dp0"
set "GOROOT=D:\dev\go"
set "JAVA_HOME=D:\Android\jdk-17.0.20.1+1"
set "ANDROID_HOME=D:\Android"
set "ANDROID_SDK_ROOT=D:\Android"
set "ANDROID_NDK_HOME=D:\Android\ndk\28.2.13676358"
set "PUB_CACHE=%TEMP%\watcher-pub-cache"
set "GOCACHE=%TEMP%\watcher-go-build"
set "GOMODCACHE=%TEMP%\watcher-go-mod"
set "GOPROXY=https://goproxy.cn,direct"
set "GOSUMDB=off"
set "PYTHONUTF8=1"
set "PATH=D:\dev\flutter_expand\flutter\bin;D:\dev\go\bin;D:\dev\mingw64\bin;%JAVA_HOME%\bin;D:\Android\platform-tools;%PATH%"

if not exist "%ROOT%scripts\build_windows.py" (
  echo ERROR: scripts\build_windows.py was not found.
  exit /b 2
)
if not exist "D:\dev\mingw64\bin\x86_64-w64-mingw32-gcc.exe" (
  echo ERROR: MinGW-w64 was not found at D:\dev\mingw64\bin.
  exit /b 2
)
where flutter >nul 2>nul
if errorlevel 1 (
  echo ERROR: Flutter was not found. Expected D:\dev\flutter_expand\flutter\bin.
  exit /b 2
)
where go >nul 2>nul
if errorlevel 1 (
  echo ERROR: Go was not found. Expected D:\dev\go\bin.
  exit /b 2
)
where py >nul 2>nul
if errorlevel 1 (
  echo ERROR: Python launcher was not found.
  exit /b 2
)
if not exist "%ROOT%bump_version.ps1" (
  echo ERROR: bump_version.ps1 was not found.
  exit /b 2
)

cd /d "%ROOT%"
if /I "%WATCHER_SKIP_VERSION_BUMP%"=="1" goto :bump_complete
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%bump_version.ps1"
set "BUMP_EXIT=%ERRORLEVEL%"
if not "%BUMP_EXIT%"=="0" goto :bump_failed

:bump_complete
echo Building the all-sources Windows release.
py -3 "%ROOT%scripts\build_windows.py" --all-sources %*
set "BUILD_EXIT=%ERRORLEVEL%"
if not "%BUILD_EXIT%"=="0" goto :failed

echo.
echo Windows build completed.
echo Executable: "%ROOT%build\windows\x64\runner\Release\watcher.exe"
echo Package: "%ROOT%dist\windows"
exit /b 0

:failed
echo.
echo Windows build failed with exit code %BUILD_EXIT%.
exit /b %BUILD_EXIT%

:bump_failed
echo.
echo Windows build stopped because the build number could not be incremented.
exit /b %BUMP_EXIT%
