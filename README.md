# 觀影者

觀影者是以 Flutter、Dart 與 Go 建置的多平台短劇瀏覽與播放應用。站源請求、播放解析、下載、媒體處理及本機媒體管理由應用程式執行；播放來源可用性依各站源當下提供的服務而定。

## 功能

本機資料使用 SQLite 交易儲存，支援舊快照遷移、寫入失敗回滾及初始化關閉時清理連線。原生核心 worker 異常退出時會結束掛起請求，後續請求可重新啟動 worker。

- 瀏覽站源分類與劇集目錄；支援站源選擇、目錄快取、更新狀態及可用的站源搜尋。
- 提供紅果、黃豆、黃劇、黃果影片、黃果 AI、黃果舊版等站源介接；各站源的分類、搜尋與播放能力依來源而異。
- 全站源版的「劇集」群組提供 DramasQ 與 ChinaQ，支援地區分類、劇集詳情、選集和播放備援線路。搜尋使用已載入目錄的本機篩選。
- 全站源版另有 Gimy 劇迷、Movieffm，以及成人群組的 AVBebe、18JAV、TinyAVideo、AVJoy。成人群組提供近期目錄和站源分類，分頁依各站源支援情況顯示。
- 線上播放與已下載影片播放，支援續播、播放速度、畫質偏好、播放錯誤復原、彈幕及自動播放下一集。黃豆試看與播放憑證過期會分開處理。
- 管理下載佇列、批次下載與下載偏好；建立本機媒體庫，合併分集並匯出 Emby 媒體資料。
- 投放至 Chromecast 或 DLNA 裝置；在 Android 使用 Google Cast Sender SDK，其他平台使用專案內的 `dart_cast` 實作。
- 在區域網路配對裝置、同步追劇與觀看狀態，並支援裝置間推送播放。
- 管理本機使用者與權限、個人觀看記錄、設定備份與還原。
- 設定來源顯示、網路代理、目錄請求並行數、下載並行數及紅果第三方備援取流。

## 本輪架構強化

- [x] `0.4.57` 目錄快照的序列化與磁碟寫入移至全域鎖外，單一寫入器合併等待中的新快照，按版本防止舊資料覆蓋新資料。

- [x] `0.4.56` 下載內容識別與請求網址分離，簽名參數更新時以伺服器驗證標記確認續傳；HLS 密鑰納入內容指紋，未知內容參數保留。

- [x] `0.4.55` 原生請求採有限佇列及獨立控制通道，排隊逾時不執行，已送出的寫入逾時提示先確認結果。

- [x] `0.4.51` 統一站源搜尋、分類、目錄分頁、下載與投放能力，目錄與操作入口採用同一份能力資料。
- [x] `0.4.52` 日期型集數按日期排序，特別篇自然排序；觀看紀錄保存來源集數 ID，續播優先比對 ID，舊紀錄保留集數比對。
- [x] `0.4.53` 同影片觀看紀錄依更新時間合併，同時間使用固定規則決定；並行刪除保護新更新，異常舊時間不阻斷提交。
- [x] `0.4.54` 背景服務等待啟動與更新結束後釋放資源，重複停止只收尾一次；資料庫失聯不重播不確定的提交。加入合成資料故障與衝突案例。
- [ ] Android 實機快速重啟背景服務、播放與投放驗證。

故障與持久化案例使用合成資料，不請求站源圖片。自動化故障驗證不取代 Android 系統服務與播放器的實機驗證。

## 支援平台與驗證狀態

| 平台 | 建置與交付 | 播放驗證 |
|---|---|---|
| Android 手機 | 全站源 APK 提供 `armeabi-v7a`、`arm64-v8a` | 實機播放、投放及背景下載待驗證 |
| Windows 10／11 x64 | 發行 EXE 和包含執行相依的 ZIP | `0.4.21` 的打包播放器已通過合成 HLS 起播、MP4 起播與跳轉 |
| Android TV | 使用 Android APK | 實機播放、遙控焦點與電視版面待驗證 |
| iOS | 目前未列入主要交付 | 本輪未執行 iOS 驗證 |

`0.4.19` 的 AVBebe、18JAV、TinyAVideo 和 AVJoy 各抽測三個實站影片。12 個樣本皆透過原生播放代理與 Windows libmpv 起播。此紀錄涵蓋起播階段。

## 建置

在已安裝 Flutter、Go、Android SDK／NDK、Java 與 Windows 編譯工具的環境中，於專案根目錄執行建置。

```bat
build_apk.bat
build_windows.bat
```

兩個批次檔使用 `pubspec.yaml` 的現有版本。準備下一個功能版時，先在 PowerShell 執行一次 `.\bump_version.ps1`。發行時從同一個 Git tag 建置兩個平台。

Android APK 輸出至 `dist/android`。Windows 執行檔及 ZIP 套件輸出至 `dist/windows`。

Windows 已安裝 Go 與 FFmpeg 時，可執行 `py -3 scripts/smoke_windows.py --all-sources`，用合成影片檢查目前版本的 Windows ZIP。結果寫入 `build/windows-package-smoke.json`。

Android APK 可在已授權 ADB 的測試裝置上執行安裝與播放驗證。測試機需要相符的 ABI，建置電腦需要 Android SDK、ADB 和 FFmpeg。

```bat
py -3 scripts/smoke_android.py dist/android/watcher-0.4.31-arm64-v8a.apk
```

驗證會啟動 APK 隨附的播放器，透過 ADB 提供合成影片，檢查 MP4 起播與跳轉，以及切換至 HLS 後起播。結果包含 APK 版號、ABI 和 SHA-256，寫入 `build/android-package-smoke.json`。GitHub Actions 可手動啟用 `android_device_smoke`，由連接測試裝置且標示 `watcher-android` 的自架 runner 執行。

## 專案原始參考

本專案的原始引用來源為 [enginJie/guoapp](https://github.com/enginJie/guoapp)。本 README 描述觀影者目前原始碼中的功能，不沿用原專案的功能說明。
