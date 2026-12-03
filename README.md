# 觀影者

## 專案

這是以 Flutter 與 Go 原生核心構成的多平台影音應用。Flutter 負責介面與裝置整合；`native/bridge` 透過 C ABI 提供原生入口，`native/core` 處理站源、媒體、下載與本機資料。站源資料及媒體工作由應用端發出並處理。

本專案唯一 GitHub 倉庫是使用者的公開專案 [wajayen/ai_watcher](https://github.com/wajayen/ai_watcher)。原始碼的歷史參考來源標記為 [enginJie/guoapp](https://github.com/enginJie/guoapp)；此連結只用於來源註記，不是本專案的遠端、鏡像或發布位置。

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
| 2. 下載中斷恢復 | 在正式檔 rename 前保存已完整接收的長度；重啟後核對正式檔大小並補寫完成標記 | 全站源版 ARM64 APK `0.2.16+37` 已建置；中斷恢復行為未經自動化或裝置驗證 |
| 3. 區域網路首次配對 | 雙方首次配對均顯示裝置 ID 與 SHA-256 憑證指紋並明確確認；未配對裝置不自動連線 | 全站源版 ARM64 APK `0.2.16+38` 已建置；雙裝置配對與指紋核對未驗證 |
| 4. 取消讀取競態 | 先確認併發讀取容量，再取消同工作階段的舊請求，避免容量滿載時新舊請求都失敗 | 全站源版 ARM64 APK `0.2.16+39` 已建置；競態行為未經自動化或裝置驗證 |
| 5. 站源播放憑證刷新競態 | 同一批等待請求共用憑證刷新結果，避免刷新失敗時併發請求依序重試並放大來源端負載 | 全站源版 ARM64 APK `0.2.16+40` 已建置；併發故障行為未經自動化或裝置驗證 |
| 6. `nativeEngine` 模組整理 | 將資料與持久化、讀取請求、設定、區網、播放、站源目錄狀態拆成內嵌元件；保留既有欄位提升存取方式 | 第一階段全站源版 ARM64 APK `0.2.16+41` 已建置；後續服務邊界整理與平台驗證尚未完成 |
| 7. 紅果空回應恢復與診斷 | App 播放接口遇到空 200 時依設定重試；記錄 OpenHG/App 接口狀態碼、主機與回應類型，不記錄播放 ID、Cookie 或回應內容 | 使用者提供 `0.2.16+42` 檢測紀錄，V5/App 仍返回空資料；上游空回應問題尚未解決 |
| 8. 紅果備援接口 TLS 協商 | 備援 API 專用 HTTP/1.1 傳輸，禁用 H2 並省略 ALPN，避免協定拒絕及 HTTP/3 逾時 | 全站源版 ARM64 APK `0.2.16+46` 已建置；執行期連線與播放尚待使用端確認 |
| 9. 紅果 App 預熱取流 | 將匿名裝置註冊版本、V5 播放版本與 Medusa 狀態對齊為 7.4.5.32 / 312；+48 的四個預熱主機皆回 HTTP 200 空 body，因此 +49 會在舊身份尚未對齊時重新註冊 | 全站源版 ARM64 APK `0.2.16+49` 已建置；使用者回報四個預熱主機均 HTTP 200 空 body，播放仍失敗 |
| 10. 紅果網頁播放回退 | 公開播放頁改走 `novelquickapp.com/player/{series_id}/{video_id}`，限制 HTML 解析 2 MiB，支援 JSON-LD `TVEpisode.contentUrl`；使用者實測此頁 HTTP 404，已下調回退順位 | 全站源版 ARM64 APK `0.2.16+50` 已建置；此路線無效，保留為低順位回退 |
| 11. 紅果 V5 空回應修正 | 補齊 Medusa V5 裝置／程序封包、程序令牌、計數器與旗標；空回應不再盲目重註冊匿名身份；網頁 404 路線移至 App 取流之後 | 全站源版 ARM64 APK `0.2.16+51` 已建置；未執行測試或實機播放驗證 |
| 12. 紅果未簽章 `video_tab` 取流候選 | 依社群裝置端案例，以匿名裝置資料、播放頁 User-Agent 與 `video_tab/multi_video_model/v1` 參數發送未簽章 GET；只接受回應中與所選集數 ID 完全相符的媒體模型，再交由既有解析器處理 | 全站源版 ARM64 APK `0.2.16+52` 已建置，供使用者實機驗證；本機網路未取得可用媒體，播放能力尚未確認 |
| 12. 紅果 `video_tab` 取流候選 | 依社群裝置端案例，以匿名裝置資料與 `video_tab/multi_video_model/v1` 參數查詢，嚴格比對所選集數 ID | 全站源版 ARM64 APK `0.2.16+52` 已建置；使用者回報四個節點皆 HTTP 200 空 body，確認未簽章 GET 無效 |
| 13. 紅果 V5 簽章 `video_tab` 回退 | 以註冊身份及 7.4.5.32 裝置參數產生 V5 Helios/Medusa 簽章，保留相同 query 原文；支援 `data.1004[video_id]` 分組模型；遇到限流提示即停止跨主機重試 | 全站源版 ARM64 APK `0.2.16+53` 已建置，待使用者實機驗證；尚未確認取得播放媒體 |

最新全站源版為 `0.2.16+53`：`dist/android/watcher-0.2.16+53-arm64-v8a.apk`。取流請求參考 [openhongguo V5 播放協議 PR #13](https://github.com/beilunyang/openhongguo/pull/13)、[hongguoTV PR #114](https://github.com/N3urda/hongguoTV/pull/114) 與 [PR #122](https://github.com/N3urda/hongguoTV/pull/122)。第三方實測只代表其自身身份、版本與網路條件；本版本仍待使用者實機確認。舊版 APK 見 `dist/android`。

本輪沒有執行 Flutter / Go 自動化測試、靜態分析、裝置安裝或執行期驗收。APK 建置成功只確認該配置可編譯與打包，不代表功能已驗收。紅果 V5 欄位修正參考 [N3urda/hongguoTV PR #122](https://github.com/N3urda/hongguoTV/pull/122) 與其 [V5 欄位驗證紀錄](https://github.com/N3urda/hongguoTV/blob/main/kotlin-tv/SIGNING_V5.md)；這些是第三方匿名接口實測結果，不代表紅果官方 API 或本站實機驗收。

## Android 建置

需配置 Flutter、Go、JDK 17、Android SDK 與專案使用的 NDK。

~~~powershell

python scripts/build_android.py --all-sources --abi arm64-v8a
~~~

依本輪要求，建置指令預設只使用 `--all-sources`；只有使用者另行指定時才建置紅果版。

## 源碼修改與提交

修改直接在本 Git 倉庫進行。版本調整後，使用 `python scripts/finish_task.py --message "變更說明"` 建立本機提交與恢復 tag。依 `pubspec.yaml` 建置號每十個版本同步一次 GitHub；建置號能被 10 整除時，推送目前分支與 tag 到公開倉庫 `origin`，並將全站源 APK 上傳為該版 Release 附件。其他版本只建立本機提交與 tag，不推送、不發布 APK；使用者另行要求立即同步時除外。
