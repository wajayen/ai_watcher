# 真果鑑

## 專案

這是以 Flutter 與 Go 原生核心構成的多平台影音應用。Flutter 負責介面與裝置整合；`native/bridge` 透過 C ABI 提供原生入口，`native/core` 處理站源、媒體、下載與本機資料。站源資料及媒體工作由應用端發出並處理。

本專案唯一 GitHub 倉庫是使用者的私有專案 [wajayen/ai_watcher](https://github.com/wajayen/ai_watcher)。原始碼的歷史參考來源標記為 [enginJie/guoapp](https://github.com/enginJie/guoapp)；此連結只用於來源註記，不是本專案的遠端、鏡像或發布位置。

## 原始碼功能

- **站源瀏覽與搜尋**：載入分類與目錄、分頁、快取、站源健康狀態、紅果搜尋與聯想，以及可匯入和管理的規則站源。
- **劇集資料與播放**：讀取劇集詳情和分集，解析播放媒體，提供替代播放路線、預載及播放恢復；紅果播放路徑含彈幕資料處理。
- **下載**：提供下載佇列、批次控制、背景工作、續傳、HLS 資源處理、下載位置設定及本機影片播放。
- **媒體整理**：透過媒體流程模組執行合併、媒體庫整理與匯出。
- **個人資料**：保存本機使用者、追劇狀態、觀看進度、偏好與備份資料。
- **裝置互聯**：包含區域網路裝置探索、追劇資料同步及播放接續流程。
- **介面與控制**：包含手機、鍵盤和電視遙控操作路徑、主題、資源與網路設定。

以上是原始碼中的功能範圍，不表示每項功能都已完成平台驗收。具體站源是否可用，仍取決於站源回應及網路環境。

## 原始碼結構

| 路徑 | 責任 |
| --- | --- |
| `lib/` | Flutter 畫面、播放控制、狀態、儲存及原生核心橋接 |
| `native/bridge/` | Go 與 Flutter 之間的 C ABI |
| `native/core/` | 站源解析、播放、下載、快取、區域網路及媒體資料處理 |
| `android/`、`windows/`、`ios/` | 平台工程與原生整合 |
| `scripts/` | 原生核心、應用打包與版本保存工具 |
| `test/`、`integration_test/`、`native/core/*_test.go` | Flutter、整合及 Go 自動化檢查來源 |

Flutter 原生橋接程式包含 Android、Windows 與 iOS 載入路徑；本輪只實際建置 Android ARM64 APK。其他平台狀態不由程式分支推定為已驗收。

## 本輪修改進度

依序完成每項修正及 Android ARM64 APK 建置，之後才拆分 `nativeEngine`。以下狀態以本輪實際操作為準：

| 項目 | 修改內容 | 狀態 |
| --- | --- | --- |
| 1. 原生請求輸入邊界 | 嚴格解析 JSON、拒絕未知欄位，限制請求及巢狀資料欄位大小與數量 | 紅果版與全站源版 ARM64 APK 均已建置；行為測試與裝置驗證未執行 |
| 2. 下載中斷恢復 | 明確處理媒體檔與完成索引的提交順序及重啟恢復 | 尚未開始 |
| 3. 區域網路首次配對 | 明確處理裝置憑證指紋確認與已配對狀態 | 尚未開始 |
| 4. 取消讀取競態 | 核對新舊請求、序號及取消時序 | 尚未開始 |
| 5. 站源訪客授權競態 | 核對併發授權、失效更新、取消與重試時序 | 尚未開始 |
| 6. `nativeEngine` 模組整理 | 前五項完成後才開始拆分責任邊界 | 尚未開始 |

第一項目前版本為 `0.2.16+36`。紅果版 APK：`dist/android/hongguojian-0.2.16+36-arm64-v8a.apk`；全站源版 APK：`dist/android/watcher-0.2.16+36-arm64-v8a.apk`。建置時 Flutter 提示 `ffmpeg_kit_flutter_new_min_gpl` 與 `nsd_android` 使用 Kotlin Gradle Plugin；此警告未阻止 APK 產生。

本輪沒有執行 Flutter / Go 自動化測試、靜態分析、裝置安裝或執行期驗收。APK 建置成功只確認該配置可編譯與打包，不代表功能已驗收。

## Android 建置

需配置 Flutter、Go、JDK 17、Android SDK 與專案使用的 NDK。

~~~powershell
python scripts/build_android.py --abi arm64-v8a
python scripts/build_android.py --all-sources --abi arm64-v8a
~~~

預設命令建置紅果配置；加入 `--all-sources` 建置含完整站源配置。安裝包與 SHA256 清單輸出至 `dist/android/`。簽章取決於本機 Android 簽署設定。

## 源碼修改與提交

修改直接在本 Git 倉庫進行。版本調整後，使用 `python scripts/finish_task.py --message "變更說明"` 建立本機提交與恢復 tag。使用者要求同步時，只推送到私有倉庫 `origin`。