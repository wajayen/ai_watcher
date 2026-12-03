package core

import (
	"crypto/tls"
	"net/http"
	"strings"
)

type protocolFallbackTransport struct {
	base     http.RoundTripper
	http1    *http.Transport
	hostname string
}

func (transport *protocolFallbackTransport) RoundTrip(request *http.Request) (*http.Response, error) {
	if request.URL.Scheme == "https" && strings.EqualFold(request.URL.Hostname(), transport.hostname) {
		return transport.http1.RoundTrip(request)
	}
	return transport.base.RoundTrip(request)
}

func (transport *protocolFallbackTransport) CloseIdleConnections() {
	if closer, ok := transport.base.(interface{ CloseIdleConnections() }); ok {
		closer.CloseIdleConnections()
	}
	transport.http1.CloseIdleConnections()
}

func newProtocolFallbackTransport(base http.RoundTripper, standard *http.Transport, hostname string) *protocolFallbackTransport {
	http1 := standard.Clone()
	http1.ForceAttemptHTTP2 = false
	http1.TLSNextProto = map[string]func(string, *tls.Conn) http.RoundTripper{}
	if http1.TLSClientConfig == nil {
		http1.TLSClientConfig = &tls.Config{MinVersion: tls.VersionTLS12}
	} else {
		http1.TLSClientConfig = http1.TLSClientConfig.Clone()
	}
	http1.TLSClientConfig.NextProtos = []string{"http/1.1"}
	return &protocolFallbackTransport{base: base, http1: http1, hostname: hostname}
}
