//go:build livemissavdiag

package core

import (
    "context"
    "os"
    "testing"
    "time"
)

func TestLiveMissavDiag(t *testing.T) {
    dir := mustTempDir(t)
    engine, err := newNativeEngine(dir)
    if err != nil {
        t.Fatal(err)
    }
    ctx, cancel := context.WithTimeout(context.Background(), 4*time.Minute)
    defer cancel()
    start := time.Now()
    page, err := engine.nativeCatalog(ctx, nativeInput{Source: sourceMissav, Page: 1, Force: true})
    t.Logf("catalog elapsed=%s err=%v items=%d", time.Since(start), err, len(page.Items))
    {
        body, bodyErr := engine.downloader.fetchProviderText(ctx, "https://missav.ws/", "https://missav.ws/")
        t.Logf("providerText err=%v len=%d", bodyErr, len(body))
        if body != "" {
            os.WriteFile("C:/Users/waja/AppData/Local/Temp/missav_engine.html", []byte(body), 0644)
            items := missavSite.parseCatalog(body)
            t.Logf("engine parseCatalog items=%d", len(items))
        }
    }

    logPath := dir + "/logs/app.log"
    if data, readErr := os.ReadFile(logPath); readErr == nil {
        lines := splitLines(string(data))
        for _, line := range lines {
            t.Logf("diag %s", line)
        }
    } else {
        t.Logf("no diag log: %v", readErr)
    }
}

func splitLines(s string) []string {
    var out []string
    cur := ""
    for _, c := range s {
        if c == '\n' {
            if cur != "" {
                out = append(out, cur)
            }
            cur = ""
            continue
        }
        cur += string(c)
    }
    if cur != "" {
        out = append(out, cur)
    }
    return out
}
