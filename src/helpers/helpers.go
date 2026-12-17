package helpers

import (
	"github.com/cert-manager/cert-manager/pkg/issuer/acme/dns/util"
	"io"
	"k8s.io/klog/v2"
	"net/http"
	"strings"
)

const duckDNSSuffix = ".duckdns.org"

// maxResponseBodySize caps how much of a response is read. DuckDNS replies
// with a few short lines.
const maxResponseBodySize = 4 << 10

func GetDomainName(DNSName string) string {
	domainName := util.UnFqdn(DNSName) // Remove trailing dot (domain.duckdns.org. -> domain.duckdns.org)
	domainName = strings.TrimSuffix(domainName, duckDNSSuffix)

	split := strings.Split(domainName, ".")

	// If it's prefix.domain, return domain
	if len(split) == 2 {
		return split[1]
	} else {
		return domainName
	}
}

// GetResponseBody reads at most maxResponseBodySize bytes of the body, closes
// it, and returns it with newlines replaced by tabs.
func GetResponseBody(res *http.Response) (string, error) {
	defer func() { _ = res.Body.Close() }()
	body, err := io.ReadAll(io.LimitReader(res.Body, maxResponseBodySize))
	if err != nil {
		klog.Errorf("Unable to get body from response")
		return "", err
	}
	result := string(body)
	result = strings.ReplaceAll(result, "\n", "\t")
	return result, err
}
