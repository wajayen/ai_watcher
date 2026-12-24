package core

import (
	"encoding/json"
	"testing"
)

func TestNormalizeHongguoFallbackText(t *testing.T) {
	if normalizeHongguoFallbackText("一纸休书后，我手握空间带娘家致富！") != normalizeHongguoFallbackText("一纸休书后我手握空间带娘家致富") {
		t.Fatal("标点与空白应被忽略")
	}
	if hongguoFallbackTitleMatches("一纸休书后，我手握空间带娘家致富", "一纸休书后我手握空间带娘家致富短剧") != true {
		t.Fatal("子串匹配应命中")
	}
	if hongguoFallbackTitleMatches("无关剧名", "一纸休书后") != false {
		t.Fatal("不相关名称不应命中")
	}
}

func TestPickHemaBookPrefersExactMatch(t *testing.T) {
	books := []hemaBook{
		{BookID: "1", BookName: "近似剧名甲"},
		{BookID: "2", BookName: "一纸休书后我手握空间带娘家致富"},
	}
	book := pickHemaBook(books, "一纸休书后，我手握空间带娘家致富")
	if book == nil || book.BookID != "2" {
		t.Fatalf("应选中完全匹配剧集，得到 %+v", book)
	}
}

func TestPickHemaChapterByIndexThenTitle(t *testing.T) {
	chapters := []hemaChapter{
		{ChapterIndex: 1, ChapterName: "第一集"},
		{ChapterIndex: 3, ChapterName: "第三集"},
	}
	if chapter, ok := pickHemaChapter(chapters, 3, ""); !ok || chapter.ChapterName != "第三集" {
		t.Fatal("应按集数序号选中第三集")
	}
	if chapter, ok := pickHemaChapter(chapters, 99, "第三集"); !ok || chapter.ChapterIndex != 3 {
		t.Fatal("序号未命中时应按集名匹配")
	}
	if _, ok := pickHemaChapter(chapters, 99, "不存在的集"); ok {
		t.Fatal("无匹配时应返回失败")
	}
}

func TestHemaChapterMediaPrefers720pMP4(t *testing.T) {
	chapter := hemaChapter{MP4: "https://cdn/a.mp4", MP4720p: "https://cdn/a.720p.narrowv3.mp4", M3U8: "https://cdn/a.m3u8"}
	media := hemaChapterMedia(chapter)
	if media.URL != "https://cdn/a.720p.narrowv3.mp4" || media.MimeType != "video/mp4" || media.Referer != hemaBaseURL+"/" {
		t.Fatalf("应优先 720p MP4 直連，得到 %+v", media)
	}
}

func TestXifanFallbackExtractsMediaURL(t *testing.T) {
	body := `{"data":{"list":[{"id":"77","name":"一纸休书后"}]},"watch":{"url":"https://cdn.xifan.com/v/77/1.mp4"}}`
	var payload struct {
		Data struct {
			List []map[string]any `json:"list"`
		} `json:"data"`
	}
	if err := json.Unmarshal([]byte(body), &payload); err != nil {
		t.Fatal(err)
	}
	if m := fallbackHTTPMediaRegex.FindString(body); m != "https://cdn.xifan.com/v/77/1.mp4" {
		t.Fatalf("应提取第一个媒体地址，得到 %q", m)
	}
}

