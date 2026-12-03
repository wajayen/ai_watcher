# 觀影者

觀影者是以 Flutter 開發的多端短劇瀏覽與播放應用。站源請求、內容解析、播放、下載與媒體管理由使用者裝置執行；應用不依賴本專案自架的遠端播放轉送服務。

## 原始來源

本專案源自 [enginJie/guoapp](https://github.com/enginJie/guoapp)。本倉庫保留原始引用來源；以下功能與平台狀態依照本專案目前原始碼整理，不沿用原專案 README 的版本、功能或進度說明。

## 目前功能

- 瀏覽紅果、黃劇、黃豆、黃果視頻、黃果 AI 與黃果舊版站源；一般版建置與全站源版建置可使用不同站源範圍。
- 站源目錄、分類、搜尋、紅果推薦與榜單瀏覽，並提供本機目錄快取和站源狀態檢視。
- 劇集詳情、分集選擇、線上播放、備用播放線路、播放恢復、續播與彈幕。
- 單集與批次下載、下載佇列控制、下載內容的本機播放和儲存位置管理。
- 收藏、觀看記錄、播放偏好、本機使用者設定與多使用者資料隔離。
- 本機媒體庫瀏覽、影片資料檢視、合併工作佇列與匯出流程。
- 區域網路裝置互聯，可同步部分個人資料並將播放交接至其他裝置。
- Android TV 版面及遙控器焦點操作；Windows 桌面版視窗與鍵盤操作。

## 技術架構

Flutter 負責介面與平台整合；Go 原生核心透過 FFI 提供站源、目錄快取、播放解析、下載、媒體儲存及區域網路功能。影片播放使用 `media_kit` / `libmpv`。使用者資料與媒體檔案保存在裝置本機；連線站源時仍會直接存取相應第三方服務。

## 平台與發佈狀態

目前 `pubspec.yaml` 版本為 `0.3.0`。已產生 Android ARM64 APK 與 Windows x64 發佈套件；Windows ZIP 包含執行所需檔案，請解壓後啟動 `watcher.exe`。單獨的 EXE 不包含完整執行環境。

原始碼包含 Android、Windows、Android TV 與 iOS 的平台整合。Android TV 與 iOS 的實機行為尚未完成集中驗證；建置成功或程式碼存在不等於平台驗收通過。依目前開發約定，測試與回歸暫停，待安排後集中執行。

Windows 發佈套件曾以明確 CMake 安裝路徑完成封裝；目前 `scripts/build_windows.py` 在本機工具鏈的 CMake 安裝階段仍可能遇到安裝路徑產生式問題，該腳本的完整一鍵建置尚待修正與驗證。

## 建置入口

建置環境需包含 Flutter、Go 1.24.1 或相容版本，以及各平台所需的原生 SDK 和編譯工具。專案提供下列建置腳本：

```powershell
python scripts/build_android.py
python scripts/build_android.py --all-sources
python scripts/build_windows.py --all-sources
```

一般 Android 建置使用預設站源範圍；加入 `--all-sources` 可建置全站源版本。Windows 建置目前需留意上方所述的 CMake 安裝階段限制。
