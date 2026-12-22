package core

import (
	"encoding/base64"
	"net/url"
	"testing"
	"time"
)

func TestSignHongguoPlaybackV5MatchesN3Fixture(t *testing.T) {
	body, err := base64.StdEncoding.DecodeString("H4sIAAECAwQ=")
	if err != nil {
		t.Fatalf("decode body: %v", err)
	}
	values := url.Values{
		"device_id":     {"123"},
		"iid":           {"456"},
		"cdid":          {"synthetic"},
		"version_name":  {"7.4.5.32"},
		"channel":       {"update_64"},
		"os_version":    {"16"},
		"device_type":   {"TestTV"},
	}
	now := time.UnixMilli(1800000000003)
	signed, err := signHongguoPlaybackV5("https://example.test/model", values, body, now, hongguoV5Field21)
	if err != nil {
		t.Fatalf("sign: %v", err)
	}
	wantURL := "https://example.test/model?device_id=123&iid=456&cdid=synthetic&version_name=7.4.5.32&channel=update_64&os_version=16&device_type=TestTV&_rticket=1800000000003"
	if signed.URL != wantURL {
		t.Fatalf("url mismatch:\n got %s\nwant %s", signed.URL, wantURL)
	}
	if signed.Headers["x-khronos"] != "1800000000" {
		t.Fatalf("x-khronos mismatch: %s", signed.Headers["x-khronos"])
	}
	if signed.Headers["x-ss-stub"] != "8311EA30C1C81ED466F1C2D5BB128C5F" {
		t.Fatalf("x-ss-stub mismatch: %s", signed.Headers["x-ss-stub"])
	}
	if signed.Headers["x-medusa"] == "" || signed.Headers["x-helios"] == "" {
		t.Fatalf("medusa/helios headers empty")
	}
}
