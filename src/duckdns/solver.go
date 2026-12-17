package duckdns

import (
	"context"
	"fmt"
	"net/http"
	"strings"

	"github.com/cert-manager/cert-manager/pkg/acme/webhook/apis/acme/v1alpha1"
	"github.com/csp33/cert-manager-duckdns-webhook/src/config"
	"github.com/csp33/cert-manager-duckdns-webhook/src/helpers"
	"k8s.io/client-go/kubernetes"
	"k8s.io/client-go/rest"
	"k8s.io/klog/v2"
)

type connectorCreatorFunc func(token string) *Connector

type Solver struct {
	client           kubernetes.Interface
	connectorCreator connectorCreatorFunc
}

func NewSolver(client kubernetes.Interface) *Solver {
	return &Solver{
		client:           client,
		connectorCreator: NewConnector,
	}
}

func (solver *Solver) Name() string {
	return "duckdns"
}

func (solver *Solver) Initialize(kubeClientConfig *rest.Config, _ <-chan struct{}) error {
	cl, err := kubernetes.NewForConfig(kubeClientConfig)
	if err != nil {
		return err
	}
	solver.client = cl

	return nil
}

func (solver *Solver) Present(ch *v1alpha1.ChallengeRequest) error {
	connector, domain, err := solver.createDuckDNSConnector(ch)
	if err != nil {
		return err
	}

	res, err := connector.SetTXTRecord(context.Background(), domain, ch.Key)
	if err != nil {
		klog.Errorf("Failed to set TXT record: %v", err)
		return err
	}
	body, err := helpers.GetResponseBody(res)
	if err != nil {
		klog.Errorf("Failed to get response body for request %v", res)
		return err
	}
	klog.Infof("Got status %v body %v when updating TXT record with %v for %v", res.Status, body, ch.Key, ch.ResolvedFQDN)
	return checkResponse(res, body)
}

func (solver *Solver) CleanUp(ch *v1alpha1.ChallengeRequest) error {
	connector, domain, err := solver.createDuckDNSConnector(ch)
	if err != nil {
		return err
	}

	res, err := connector.CleanTXTRecord(context.Background(), domain)
	if err != nil {
		klog.Errorf("Failed to clean TXT record for DNS %v: %v", ch.DNSName, err)
		return err
	}
	body, err := helpers.GetResponseBody(res)
	if err != nil {
		klog.Errorf("Failed to get response body for request %v", res)
		return err
	}
	klog.Infof("Got status %v body %v when cleaning TXT record for %v", res.Status, body, ch.ResolvedFQDN)

	return checkResponse(res, body)
}

// checkResponse returns an error unless DuckDNS accepted the update. DuckDNS
// answers a bad token or domain with HTTP 200 and the body "KO".
func checkResponse(res *http.Response, body string) error {
	if res.StatusCode != http.StatusOK || !strings.HasPrefix(body, "OK") {
		return fmt.Errorf("DuckDNS rejected the update: status %q, body %q", res.Status, body)
	}
	return nil
}

func (solver *Solver) createDuckDNSConnector(ch *v1alpha1.ChallengeRequest) (*Connector, string, error) {
	cfg, err := config.LoadConfig(ch.Config)
	if err != nil {
		klog.Errorf("Unable to load config: %v", err)
		return nil, "", err
	}

	token, err := config.GetDuckDNSToken(solver.client, &cfg, ch.ResourceNamespace)
	if err != nil {
		klog.Errorf("Unable to get token: %v", err)
		return nil, "", err
	}

	domain := helpers.GetDomainName(ch.DNSName)

	connector := solver.connectorCreator(*token)
	return connector, domain, nil
}
