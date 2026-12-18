package duckdns

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/stretchr/testify/assert"
)

func TestSetTXTRecord(t *testing.T) {
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		assert.Equal(t, "GET", r.Method)
		assert.Contains(t, r.URL.RawQuery, "domains=test.domain")
		assert.Contains(t, r.URL.RawQuery, "token=test_token")
		q := r.URL.Query()
		assert.Equal(t, []string{"test_txt"}, q["txt"])
		assert.NotContains(t, q, "clear")
		w.WriteHeader(http.StatusOK)
	}))
	defer ts.Close()

	connector := NewConnector("test_token")
	connector.updateURL = ts.URL

	res, err := connector.SetTXTRecord(context.Background(), "test.domain", "test_txt")
	assert.NoError(t, err)
	assert.Equal(t, http.StatusOK, res.StatusCode)
}

func TestCleanTXTRecord(t *testing.T) {
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		assert.Equal(t, "GET", r.Method)
		assert.Contains(t, r.URL.RawQuery, "domains=test.domain")
		assert.Contains(t, r.URL.RawQuery, "token=test_token")
		// Without a txt key DuckDNS clears the domain's IP, not the TXT record.
		q := r.URL.Query()
		assert.Equal(t, []string{""}, q["txt"])
		assert.Equal(t, []string{"true"}, q["clear"])
		w.WriteHeader(http.StatusOK)
	}))
	defer ts.Close()

	connector := NewConnector("test_token")
	connector.updateURL = ts.URL

	res, err := connector.CleanTXTRecord(context.Background(), "test.domain")
	assert.NoError(t, err)
	assert.Equal(t, http.StatusOK, res.StatusCode)
}

func TestUpdateTXTRecordErrorDoesNotLeakToken(t *testing.T) {
	ts := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {}))
	ts.Close() // Requests to a closed server fail with a *url.Error.

	connector := NewConnector("secret_token")
	connector.updateURL = ts.URL

	for name, call := range map[string]func() (*http.Response, error){
		"set": func() (*http.Response, error) {
			return connector.SetTXTRecord(context.Background(), "test.domain", "test_txt")
		},
		"clean": func() (*http.Response, error) { return connector.CleanTXTRecord(context.Background(), "test.domain") },
	} {
		t.Run(name, func(t *testing.T) {
			_, err := call()
			assert.Error(t, err)
			assert.NotContains(t, err.Error(), "secret_token")
			assert.Contains(t, err.Error(), "token=REDACTED")
		})
	}
}

func TestNewConnectorUpdateURL(t *testing.T) {
	assert.Equal(t, defaultUpdateURL, NewConnector("t").updateURL)

	t.Setenv(updateURLEnv, "http://fake-duckdns/update")
	assert.Equal(t, "http://fake-duckdns/update", NewConnector("t").updateURL)
}
