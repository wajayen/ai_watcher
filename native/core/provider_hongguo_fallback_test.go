package core

import (
	"encoding/json"
	"testing"
)

func TestNormalizeHongguoFallbackText(t *testing.T) {
	if normalizeHongguoFallbackText("一纸休書后，我手握空間带娘家致富！") != normalizeHongguoFallbackText("一纸休書后我手握空間带娘家致富") {
		t.Fatal("標点与空白應被忽略")
	}
	if hongguoFallbackTitleMatches("一纸休書后，我手握空間带娘家致富", "一纸休書后我手握空間带娘家致富短劇") != true {
		t.Fatal("子串匹配應命中")
	}
	if hongguoFallbackTitleMatches("無关劇名", "一纸休書后") != false {
		t.Fatal("不相关名稱不應命中")
	}
}

func TestPickHemaBookPrefersExactMatch(t *testing.T) {
	books := []hemaBook{
		{BookID: "1", BookName: "近似劇名甲"},
		{BookID: "2", BookName: "一纸休書后我手握空間带娘家致富"},
	}
	book := pickHemaBook(books, "一纸休書后，我手握空間带娘家致富")
	if book == nil || book.BookID != "2" {
		t.Fatalf("應選中完全匹配劇集，得到 %+v", book)
	}
}

func TestPickHemaChapterByIndexThenTitle(t *testing.T) {
	chapters := []hemaChapter{
		{ChapterIndex: 1, ChapterName: "第一集"},
		{ChapterIndex: 3, ChapterName: "第三集"},
	}
	if chapter, ok := pickHemaChapter(chapters, 3, ""); !ok || chapter.ChapterName != "第三集" {
		t.Fatal("應按集数序號選中第三集")
	}
	if chapter, ok := pickHemaChapter(chapters, 99, "第三集"); !ok || chapter.ChapterIndex != 3 {
		t.Fatal("序號未命中時應按集名匹配")
	}
	if _, ok := pickHemaChapter(chapters, 99, "不存在的集"); ok {
		t.Fatal("無匹配時應返回失敗")
	}
}

func TestHemaChapterMediaPrefers720pMP4(t *testing.T) {
	chapter := hemaChapter{MP4: "https://cdn/a.mp4", MP4720p: "https://cdn/a.720p.narrowv3.mp4", M3U8: "https://cdn/a.m3u8"}
	media := hemaChapterMedia(chapter)
	if media.URL != "https://cdn/a.720p.narrowv3.mp4" || media.MimeType != "video/mp4" || media.Referer != hemaBaseURL+"/" {
		t.Fatalf("應优先 720p MP4 直連，得到 %+v", media)
	}
}

func TestXifanFallbackExtractsMediaURL(t *testing.T) {
	body := `{"data":{"list":[{"id":"77","name":"一纸休書后"}]},"watch":{"url":"https://cdn.xifan.com/v/77/1.mp4"}}`
	var payload struct {
		Data struct {
			List []map[string]any `json:"list"`
		} `json:"data"`
	}
	if err := json.Unmarshal([]byte(body), &payload); err != nil {
		t.Fatal(err)
	}
	if m := fallbackHTTPMediaRegex.FindString(body); m != "https://cdn.xifan.com/v/77/1.mp4" {
		t.Fatalf("應提取第一个媒体地址，得到 %q", m)
	}
}

