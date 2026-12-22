@echo off
setlocal

set "ROOT=%~dp0"
set "GOROOT=C:\ai\sdk\go"
set "JAVA_HOME=C:\ai\sdk\jdk-17"
set "ANDROID_HOME=C:\ai\sdk\android"
set "ANDROID_SDK_ROOT=C:\ai\sdk\android"
set "ANDROID_NDK_HOME=C:\ai\sdk\android\ndk\28.2.13676358"
set "PUB_CACHE=%TEMP%\watcher-pub-cache"
set "GOCACHE=%TEMP%\watcher-go-build"
set "GOMODCACHE=%TEMP%\watcher-go-mod"
set "GOPROXY=https://goproxy.cn,direct"
set "GOSUMDB=off"
set "PYTHONUTF8=1"
set "PATH=C:\ai\sdk\flutter\bin;C:\ai\sdk\go\bin;C:\mingw64\mingw64\bin;%JAVA_HOME%\bin;C:\ai\sdk\android\platform-tools;%PATH%"

if not exist "%ROOT%scripts\build_windows.py" (
  echo ERROR: scripts\build_windows.py was not found.
  exit /b 2
)
if not exist "C:\mingw64\mingw64\bin\x86_64-w64-mingw32-gcc.exe" (
  echo ERROR: MinGW-w64 was not found at C:\mingw64\mingw64\bin.
  exit /b 2
)
where flutter >nul 2>nul
if errorlevel 1 (
  echo ERROR: Flutter was not found. Expected C:\ai\sdk\flutter\bin.
  exit /b 2
)
where go >nul 2>nul
if errorlevel 1 (
  echo ERROR: Go was not found. Expected C:\ai\sdk\go\bin.
  exit /b 2
)
where py >nul 2>nul
if errorlevel 1 (
  echo ERROR: Python launcher was not found.
  exit /b 2
)
cd /d "%ROOT%"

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
