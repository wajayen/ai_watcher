package core

import "testing"

func TestHongguoWebPreviewCannotReplaceFullEpisodeList(t *testing.T) {
	for _, tc := range []struct {
		total    string
		complete bool
	}{{"45", false}, {"3", true}} {
		body := "window._ROUTER_DATA = " + `{"loaderData":{"detail_page":{"seriesDetail":{"series_id":"700001","episode_cnt":` + tc.total + `,"vid_list":["800001","800002","800003"]}}}}`
		_, chapters, err := parseHongguoWebChapters(body, "700001")
		if tc.complete && (err != nil || len(chapters) != 3) || !tc.complete && (err == nil || len(chapters) != 0) {
			t.Fatalf("total %s: chapters=%d err=%v", tc.total, len(chapters), err)
		}
	}
}
