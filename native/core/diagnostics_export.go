package core

import (
	"io"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"time"
)

func (engine *nativeEngine) exportDiagnostics() map[string]any {
	logs := map[string]string{}
	issues := map[string]string{}
	for _, name := range []string{"app.log", "app.log.1", "app.log.2"} {
		file, err := os.Open(filepath.Join(engine.directory, "logs", name))
		if os.IsNotExist(err) {
			continue
		}
		if err != nil {
			issues[name] = "無法讀取日誌"
			continue
		}
		info, err := file.Stat()
		if err != nil {
			file.Close()
			issues[name] = "無法讀取日誌資訊"
			continue
		}
		const limit int64 = 512 * 1024
		offset := max(int64(0), info.Size()-limit)
		_, err = file.Seek(offset, io.SeekStart)
		if err != nil {
			file.Close()
			issues[name] = "無法定位日誌"
			continue
		}
		body, err := io.ReadAll(io.LimitReader(file, limit))
		file.Close()
		if err != nil {
			issues[name] = "日誌讀取中斷"
			continue
		}
		text := strings.ToValidUTF8(string(body), "�")
		if offset > 0 {
			if _, rest, found := strings.Cut(text, "\n"); found {
				text = rest
			}
		}
		text = redactConfiguredString(&engine.downloader.cfg, text)
		text = rePublicURL.ReplaceAllStringFunc(text, func(raw string) string {
			parsed, err := url.Parse(raw)
			if err != nil {
				return "[redacted URL]"
			}
			return parsed.Scheme + "://" + parsed.Hostname() + "/[redacted]"
		})
		logs[name] = text
	}
	return map[string]any{"downloadTransfers": nativeDownloadTransfers.snapshot(), "schema": 1, "time": time.Now().UTC(), "os": runtime.GOOS, "arch": runtime.GOARCH, "goVersion": runtime.Version(), "allSources": buildAllSources == "true", "logs": logs, "readIssues": issues, "bytesPerLogLimit": 512 * 1024}
}
