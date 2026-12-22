package core

import (
	"context"
	"strings"
)

func NewEdgeUnlockerForVerify(directory string) *edgeUnlocker {
	return &edgeUnlocker{dir: directory}
}

func (u *edgeUnlocker) FetchPageForVerify(ctx context.Context, targetURL string) (string, error) {
	return u.fetchPage(ctx, targetURL)
}

func AcceptGeneric(targetURL, href, html string) bool {
	if strings.Contains(html, "Just a moment") || strings.Contains(html, "cf-mitigated") ||
		strings.Contains(html, "chl_page") || strings.Contains(html, "Verifying you are human") {
		return false
	}
	return true
}

func (u *edgeUnlocker) SetAcceptGeneric() { u.accept = AcceptGeneric }

func (u *edgeUnlocker) SetAccept(fn func(string, string, string) bool) { u.accept = fn }
