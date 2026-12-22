package core

import (
	"encoding/base64"
	"net/url"
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestSignHongguoPlaybackV5MatchesN3Fixture(t *testing.T) {
	body, err := base64.StdEncoding.DecodeString("H4sIAAECAwQ=")
	if err != nil {
		t.Fatalf("decode body: %v", err)
	}
	values := url.Values{
		"aid": {"8662"}, "app_name": {"novelread"},
		"version_code": {"74532"}, "version_name": {"7.4.5.32"},
		"update_version_code": {"74532"}, "manifest_version_code": {"74532"},
		"os": {"android"}, "ssmix": {"a"}, "channel": {"update_64"},
		"device_platform": {"android"}, "device_type": {"25053RT47C"},
		"device_brand": {"Redmi"}, "os_version": {"16"}, "os_api": {"36"},
		"ac": {"wifi"}, "language": {"zh"}, "host_abi": {"arm64-v8a"},
		"iid": {"456"}, "cdid": {"synthetic"}, "device_id": {"123"},
	}
	now := time.UnixMilli(1800000000003)
	signed, err := signHongguoPlaybackV5("https://example.test/model", values, body, now, hongguoV5Field21)
	if err != nil {
		t.Fatalf("sign: %v", err)
	}
	wantPrefix := "https://example.test/model?aid=8662&app_name=novelread&version_code=74532&version_name=7.4.5.32&update_version_code=74532&manifest_version_code=74532&os=android&ssmix=a&channel=update_64&device_platform=android&device_type=25053RT47C&device_brand=Redmi&os_version=16&os_api=36&ac=wifi&language=zh&host_abi=arm64-v8a&iid=456&cdid=synthetic&device_id=123&_rticket="
	if !strings.HasPrefix(signed.URL, wantPrefix) {
		t.Fatalf("url prefix mismatch:\n got %s\nwant prefix %s", signed.URL, wantPrefix)
	}
	rts, err := strconv.ParseInt(strings.TrimPrefix(signed.URL, wantPrefix), 10, 64)
	if err != nil || rts < now.UnixMilli() || rts > now.UnixMilli()+1023 {
		t.Fatalf("rticket out of offset window: %d", rts)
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
