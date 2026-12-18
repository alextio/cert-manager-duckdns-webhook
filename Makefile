GO ?= $(shell which go)
OS ?= $(shell $(GO) env GOOS)
ARCH ?= $(shell $(GO) env GOARCH)
CWD  = $(shell pwd)

IMAGE_NAME := "ghcr.io/alextio/cert-manager-duckdns-webhook"
IMAGE_TAG := "latest"

OUT := $(shell pwd)/_out

# Kubernetes version of the etcd, kube-apiserver and kubectl binaries the
# conformance suite runs against. Keep it in step with the k8s.io modules.
ENVTEST_K8S_VERSION := 1.36.2
SETUP_ENVTEST_VERSION := v0.25.3
SETUP_ENVTEST = $(GO) run sigs.k8s.io/controller-runtime/tools/setup-envtest@$(SETUP_ENVTEST_VERSION)

HELM_FILES := $(shell find charts/cert-manager-duckdns-webhook)

check-env:
	@test $${DUCKDNS_DOMAIN?Please set environment variable DUCKDNS_DOMAIN}
	@test $${DUCKDNS_TOKEN?Please set environment variable DUCKDNS_TOKEN}

setup-env: check-env
	@rm -rf testdata;
	@cp -R testdata.example testdata;
	@sed -i.bak "s/DUCKDNS_TOKEN/${DUCKDNS_TOKEN}/g" testdata/duckdns-solver/secret.yaml && rm testdata/duckdns-solver/secret.yaml.bak


.PHONY: test
test: setup-env
	ASSETS="$$($(SETUP_ENVTEST) use $(ENVTEST_K8S_VERSION) --bin-dir $(CWD)/_test -p path)" && \
	DUCKDNS_DOMAIN_URL=$(DUCKDNS_DOMAIN).duckdns.org \
	TEST_ASSET_ETCD="$$ASSETS/etcd" \
	TEST_ASSET_KUBE_APISERVER="$$ASSETS/kube-apiserver" \
	TEST_ASSET_KUBECTL="$$ASSETS/kubectl" \
	$(GO) test -v ./src

# End-to-end test in a local k3d cluster with a fake DuckDNS; see DEV_README.md.
.PHONY: e2e
e2e:
	test/e2e/e2e.sh all

.PHONY: e2e-clean
e2e-clean:
	test/e2e/e2e.sh delete

.PHONY: clean
clean:
	# setup-envtest makes its downloads read-only.
	chmod -R u+w _test 2>/dev/null || true
	rm -r _test $(OUT)

.PHONY: build
build:
	docker build -t $(IMAGE_NAME):$(IMAGE_TAG) .

.PHONY: rendered-manifest.yaml
rendered-manifest.yaml: $(OUT)/rendered-manifest.yaml

$(OUT)/rendered-manifest.yaml: $(HELM_FILES) | $(OUT)
	helm template example-webhook charts/cert-manager-duckdns-webhook \
	    --set image.repository=$(IMAGE_NAME) \
	    --set image.tag=$(IMAGE_TAG) \
	    --set token.existingSecretName=duckdns-token \
	    > $@

$(OUT):
	mkdir -p $@
