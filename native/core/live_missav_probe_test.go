//go:build livemissav















package core















import (







	"context"







	"os"







	"testing"







	"time"







)















func TestLiveMissavStream(t *testing.T) {







	engine, err := newNativeEngine(mustTempDir(t))







	if err != nil {







		t.Fatal(err)







	}







	d := engine.downloader







	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)







	defer cancel()







	start := time.Now()







	page, err := engine.nativeCatalog(ctx, nativeInput{Source: sourceMissav, Page: 1, Force: true})







	t.Logf("catalog elapsed=%s err=%v items=%d", time.Since(start), err, len(page.Items))







	pageURL := "https://missav.ws/dldss-588"







	body, err := d.fetchProviderText(ctx, pageURL, "https://missav.ws/")







	if err != nil {







		t.Fatal(err)







	}







	t.Logf("detail len=%d", len(body))







	_ = os.WriteFile("C:/Users/waja/.codex/visualizations/2026/12/22/01a29d6c-9793-7420-8fe9-3e50d4839de5/missav_detail.html", []byte(body), 0o644)







	t.Logf("decoded=%q", decodeJSPackerM3U8(body))
	t.Logf("dict=%q", reJSPackerDict.FindString(body))







	candidates := missavSite.mediaCandidates(body, pageURL)

	t.Logf("candidates=%+v", candidates)

	if len(candidates) > 0 {

		media, err := d.resolvePlaylistCandidates(ctx, candidates)

		t.Logf("resolved url=%q err=%v", media.URL, err)

	}







	u := newEdgeUnlocker(mustTempDir(t))







	headerPage, err := u.fetchPage(ctx, "https://missav.ws/dldss-588")







	t.Logf("edge err=%v len=%d accepted=%v", err, len(headerPage), edgePageAccepted("https://missav.ws/dldss-588", "https://missav.ws/dldss-588", headerPage))







}







