package duckdns

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"os"
	"time"
)

type ConnectorInterface interface {
	SetTXTRecord(ctx context.Context, domain string, txt string) (*http.Response, error)
	CleanTXTRecord(ctx context.Context, domain string) (*http.Response, error)
}

const defaultUpdateURL = "https://www.duckdns.org/update"

// updateURLEnv overrides defaultUpdateURL. The end-to-end test points it at a
// fake DuckDNS inside the cluster.
const updateURLEnv = "DUCKDNS_UPDATE_URL"

type Connector struct {
	httpClient *http.Client
	token      string
	updateURL  string
}

func NewConnector(token string) *Connector {
	updateURL := defaultUpdateURL
	if u := os.Getenv(updateURLEnv); u != "" {
		updateURL = u
	}
	return &Connector{
		httpClient: &http.Client{Timeout: 10 * time.Second},
		token:      token,
		updateURL:  updateURL,
	}
}

func (c *Connector) SetTXTRecord(ctx context.Context, domain, txt string) (*http.Response, error) {
	return c.updateTXTRecord(ctx, domain, txt)
}

func (c *Connector) CleanTXTRecord(ctx context.Context, domain string) (*http.Response, error) {
	return c.updateTXTRecord(ctx, domain, "")
}

func (c *Connector) updateTXTRecord(ctx context.Context, domain, txt string) (*http.Response, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.updateURL, nil)
	if err != nil {
		return nil, err
	}

	q := req.URL.Query()
	q.Add("domains", domain)
	q.Add("token", c.token)
	q.Add("verbose", "true")
	// Always send txt: DuckDNS treats a request without it as an IP update,
	// so clear=true alone would clear the domain's IP address instead.
	q.Add("txt", txt)
	if txt == "" {
		q.Add("clear", "true")
	}
	req.URL.RawQuery = q.Encode()

	resp, err := c.httpClient.Do(req)
	if err != nil {
		// net/http puts the full request URL, token included, in its errors,
		// and callers log them and cert-manager copies them to the Challenge.
		var urlErr *url.Error
		if errors.As(err, &urlErr) {
			q.Set("token", "REDACTED")
			redacted := *req.URL
			redacted.RawQuery = q.Encode()
			urlErr.URL = redacted.String()
		}
		return nil, fmt.Errorf("failed to update TXT record for domain %s: %w", domain, err)
	}

	return resp, nil
}
