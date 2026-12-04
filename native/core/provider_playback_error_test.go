package core

import (
	"errors"
	"strings"
	"testing"
)

func TestProviderPlaybackErrorKeepsSourceStageAndCause(t *testing.T) {
	cause := errors.New("HTTP 200 empty body")
	err := wrapProviderPlaybackError(sourceHuangguoAI, providerPlaybackStageResolve, cause)

	var failure *providerPlaybackError
	if !errors.As(err, &failure) {
		t.Fatal("playback error type was not preserved")
	}
	if failure.source != sourceHuangguoAI || failure.stage != providerPlaybackStageResolve {
		t.Fatalf("unexpected playback failure context: %#v", failure)
	}
	if !errors.Is(err, cause) {
		t.Fatal("playback error does not unwrap its cause")
	}
	for _, part := range []string{sourceHuangguoAI, string(providerPlaybackStageResolve), cause.Error()} {
		if !strings.Contains(err.Error(), part) {
			t.Fatalf("error %q does not contain %q", err, part)
		}
	}
}

func TestProviderPlaybackErrorDoesNotWrapNil(t *testing.T) {
	if err := wrapProviderPlaybackError(sourceHongguo, providerPlaybackStageResolve, nil); err != nil {
		t.Fatalf("expected nil error, got %v", err)
	}
}
