package core

import (
	"errors"
	"fmt"
	"net/http"
	"testing"
)

func TestLANFailureClassificationPreservesTrustFailures(t *testing.T) {
	for status, code := range map[int]string{http.StatusUnauthorized: "lan_session", http.StatusForbidden: "lan_identity", http.StatusTooManyRequests: "lan_busy", http.StatusServiceUnavailable: "lan_busy", http.StatusGatewayTimeout: "lan_timeout"} {
		failure := nativeLANResponseFailure(status, "synthetic response")
		if failure.code != code {
			t.Fatalf("%d: %s", status, failure.code)
		}
	}
	var failure *nativeLANFailure
	if !errors.As(fmt.Errorf("TLS handshake: %w", nativeLANIdentityFailure("pin mismatch")), &failure) || failure.code != "lan_identity" {
		t.Fatal("certificate failure became a transient network failure")
	}
}
