package core

import (
	"testing"
	"time"
)

func TestRegistrableDomainKey(t *testing.T) {
	for _, tc := range []struct{ host, want string }{
		{"cdn.18jav.tv", "18jav.tv"},
		{"www.missav.ws", "missav.ws"},
		{"sub.jable.tv", "jable.tv"},
		{"18jav.tv", "18jav.tv"},
		{"localhost", ""},
	} {
		if got := registrableDomainKey(tc.host); got != tc.want {
			t.Fatalf("%q -> %q want %q", tc.host, got, tc.want)
		}
	}
}

func TestDomainClearancePoolSharedAcrossSubdomains(t *testing.T) {
	transport := &huangguoBrowserTransport{cfDomainCache: make(map[string]domainClearanceEntry)}
	transport.storeDomainClearance("www.18jav.tv", []string{"cf_clearance=abc123"})
	if got := transport.domainClearance("cdn.18jav.tv"); len(got) != 1 || got[0] != "cf_clearance=abc123" {
		t.Fatalf("cross-subdomain reuse failed: %v", got)
	}
	if got := transport.domainClearance("other.example"); got != nil {
		t.Fatalf("unexpected domain hit: %v", got)
	}
	transport.cfDomainMu.Lock()
	transport.cfDomainCache["18jav.tv"] = domainClearanceEntry{cookies: []string{"cf_clearance=abc123"}, expires: time.Now().Add(-time.Second)}
	transport.cfDomainMu.Unlock()
	if got := transport.domainClearance("cdn.18jav.tv"); got != nil {
		t.Fatalf("expired entry should miss: %v", got)
	}
}
