# 觀影者

觀影者是以 Flutter、Dart 與 Go 建置的多平台短劇瀏覽與播放應用。站源請求、播放解析、下載、媒體處理及本機媒體管理由應用程式執行；播放來源可用性依各站源當下提供的服務而定。

## 功能

- 瀏覽站源分類與劇集目錄；支援站源選擇、目錄快取、更新狀態及可用的站源搜尋。
- 提供紅果、黃豆、黃劇、黃果影片、黃果 AI、黃果舊版等站源介接；各站源的分類、搜尋與播放能力依來源而異。
- 全站源版另有 Gimy 劇迷、Movieffm，以及成人群組的 AVBebe、18JAV、TinyAVideo、AVJoy。成人群組目前提供近期目錄與本機篩選。
- 線上播放與已下載影片播放，支援續播、播放速度、畫質偏好、播放錯誤復原、彈幕及自動播放下一集。
- 管理下載佇列、批次下載與下載偏好；建立本機媒體庫，合併分集並匯出 Emby 媒體資料。
- 投放至 Chromecast 或 DLNA 裝置；在 Android 使用 Google Cast Sender SDK，其他平台使用專案內的 `dart_cast` 實作。
- 在區域網路配對裝置、同步追劇與觀看狀態，並支援裝置間推送播放。
- 管理本機使用者與權限、個人觀看記錄、設定備份與還原。
- 設定來源顯示、網路代理、目錄請求並行數、下載並行數及紅果第三方備援取流。

## 支援平台與驗證狀態

- Android：全站源 APK 目標為 `armeabi-v7a` 與 `arm64-v8a`。
- Windows：提供 x64 執行檔與相依檔案套件。
- Android TV：可使用 Android 版；遙控器操作與版面仍需以實機驗證。
- iOS：目前不是主要交付平台。
- `0.4.19` 的 Android v7a／v8a APK 已成功建置並核對版號與 ABI。
- `0.4.19` 的四個成人站源各抽測三個影片，皆透過原生播放代理與 Windows libmpv 起播。Android 手機與 TV 的實機播放、投放及背景下載仍待驗證。

## 建置

在已安裝 Flutter、Go、Android SDK／NDK、Java 與 Windows 編譯工具的環境中，於專案根目錄執行建置。

```bat
build_apk.bat
build_windows.bat
```

兩個批次檔使用 `pubspec.yaml` 的現有版本。準備下一個功能版時，先在 PowerShell 執行一次 `.\bump_version.ps1`。發行時從同一個 Git tag 建置兩個平台。

Android APK 輸出至 `dist/android`。Windows 執行檔及 ZIP 套件輸出至 `dist/windows`。

## 專案原始參考

本專案的原始引用來源為 [enginJie/guoapp](https://github.com/enginJie/guoapp)。本 README 描述觀影者目前原始碼中的功能，不沿用原專案的功能說明。
