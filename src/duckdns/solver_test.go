package duckdns

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/cert-manager/cert-manager/pkg/acme/webhook/apis/acme/v1alpha1"
	"github.com/stretchr/testify/assert"
	corev1 "k8s.io/api/core/v1"
	extapi "k8s.io/apiextensions-apiserver/pkg/apis/apiextensions/v1"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/client-go/kubernetes/fake"
)

func TestSolver_Name(t *testing.T) {
	solver := NewSolver(nil)
	assert.Equal(t, "duckdns", solver.Name())
}

// newTestSolver returns a solver whose token secret exists and whose
// connector talks to a mock DuckDNS that answers with status and body.
func newTestSolver(t *testing.T, status int, body string) (*Solver, *v1alpha1.ChallengeRequest) {
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(status)
		_, _ = w.Write([]byte(body))
	}))
	t.Cleanup(ts.Close)

	client := fake.NewSimpleClientset(&corev1.Secret{
		ObjectMeta: metav1.ObjectMeta{Name: "duckdns", Namespace: "cert-manager"},
		Data:       map[string][]byte{"token": []byte("test_token")},
	})
	solver := NewSolver(client)
	solver.connectorCreator = func(token string) *Connector {
		c := NewConnector(token)
		c.updateURL = ts.URL
		return c
	}

	ch := &v1alpha1.ChallengeRequest{
		DNSName:           "example.duckdns.org",
		ResolvedFQDN:      "_acme-challenge.example.duckdns.org.",
		Key:               "test_key",
		ResourceNamespace: "cert-manager",
		Config:            &extapi.JSON{Raw: []byte(`{"apiTokenSecretRef":{"name":"duckdns","key":"token"}}`)},
	}
	return solver, ch
}

func TestSolver_Response(t *testing.T) {
	tests := []struct {
		name    string
		status  int
		body    string
		wantErr bool
	}{
		{name: "OK", status: http.StatusOK, body: "OK"},
		{name: "verbose OK", status: http.StatusOK, body: "OK\n1.2.3.4\n\nUPDATED"},
		{name: "KO", status: http.StatusOK, body: "KO", wantErr: true},
		{name: "empty body", status: http.StatusOK, body: "", wantErr: true},
		{name: "server error", status: http.StatusInternalServerError, body: "OK", wantErr: true},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			solver, ch := newTestSolver(t, tt.status, tt.body)

			for op, call := range map[string]func(*v1alpha1.ChallengeRequest) error{
				"Present": solver.Present,
				"CleanUp": solver.CleanUp,
			} {
				err := call(ch)
				if tt.wantErr {
					assert.Error(t, err, op)
				} else {
					assert.NoError(t, err, op)
				}
			}
		})
	}
}
