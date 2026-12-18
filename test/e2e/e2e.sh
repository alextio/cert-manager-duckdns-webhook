#!/usr/bin/env bash
# End-to-end test: installs cert-manager and the chart in a k3d cluster, points
# the webhook at a fake DuckDNS, and sends it DNS01 challenges through the
# Kubernetes API the way cert-manager does.
#
# Usage: test/e2e/e2e.sh <command>...
#   preload  pull the k3s, k3d and cert-manager images and save them to
#            $E2E_IMAGES_DIR (CI caches that directory)
#   cluster  create the cluster from the saved images and install cert-manager
#   build    build the webhook and fake DuckDNS images
#   test     install the chart and fake DuckDNS, then run the checks
#   delete   delete the cluster
#   all      preload cluster build test
set -euo pipefail

cd "$(dirname "$0")/../.."
# shellcheck source=versions.env
source test/e2e/versions.env

CLUSTER=${E2E_CLUSTER:-duckdns-e2e}
IMAGES_DIR=${E2E_IMAGES_DIR:-$HOME/.cache/duckdns-e2e-images}
WEBHOOK_IMAGE=e2e.local/cert-manager-duckdns-webhook:e2e
FAKE_IMAGE=e2e.local/fakeduckdns:e2e
TOOLS_IMAGE=ghcr.io/k3d-io/k3d-tools:${K3D_VERSION#v}

GROUP=acme.e2e.test
# Not cert-manager's namespace, so the chart's cross-namespace RBAC is tested.
NAMESPACE=duckdns-webhook
WEBHOOK=duckdns-webhook
TOKEN_SECRET=duckdns-token
GOOD_TOKEN=good-token

# Images the host's container engine needs to create the cluster.
host_images() { echo "$K3S_IMAGE" "$TOOLS_IMAGE"; }

# Images the cluster runs. k3s imports every archive in its agent images
# directory at startup, so none of these are pulled.
node_images() {
  echo "${K3S_SYSTEM_IMAGES//,/ }"
  for c in controller webhook cainjector; do
    echo "quay.io/jetstack/cert-manager-$c:$CERT_MANAGER_VERSION"
  done
}

archive() { echo "$1/$(echo "$2" | tr '/:@' '___').tar"; }

phase() { echo "--- $1 (${SECONDS}s)"; }

preload() {
  mkdir -p "$IMAGES_DIR/host" "$IMAGES_DIR/node"
  local img dir
  for img in $(host_images) $(node_images); do
    dir=$IMAGES_DIR/node
    [[ " $(host_images) " == *" $img "* ]] && dir=$IMAGES_DIR/host
    [[ -f $(archive "$dir" "$img") ]] && continue
    docker pull -q "$img" >/dev/null
    # One archive per image: Podman can't put several in one without -m.
    docker save -o "$(archive "$dir" "$img")" "$img"
  done
}

cluster() {
  mkdir -p "$IMAGES_DIR/node"
  local f
  for f in "$IMAGES_DIR"/host/*.tar; do
    [[ -f $f ]] && docker load -q -i "$f" >/dev/null
  done

  phase "create k3d cluster"
  k3d cluster create "$CLUSTER" \
    --image "$K3S_IMAGE" \
    --no-lb \
    --k3s-arg '--disable=traefik,servicelb,metrics-server,local-storage@server:0' \
    --volume "$(cd "$IMAGES_DIR/node" && pwd):/var/lib/rancher/k3s/agent/images@server:0" \
    --wait --timeout 180s

  phase "install cert-manager"
  helm install cert-manager oci://quay.io/jetstack/charts/cert-manager \
    --version "$CERT_MANAGER_VERSION" \
    --namespace cert-manager --create-namespace \
    --set crds.enabled=true \
    --set startupapicheck.enabled=false \
    --wait --timeout 5m

  # What startupapicheck would do: wait until cert-manager's own webhook
  # accepts resources, or the chart's Issuers are rejected.
  phase "wait for cert-manager's webhook"
  local i
  for i in $(seq 60); do
    if kubectl create --dry-run=server -f - >/dev/null 2>&1 <<EOF
apiVersion: cert-manager.io/v1
kind: Issuer
metadata: {name: e2e-check, namespace: default}
spec: {selfSigned: {}}
EOF
    then return 0; fi
    sleep 2
  done
  echo "cert-manager's webhook never became ready" >&2
  return 1
}

build() {
  phase "build images"
  docker build -q -t "$WEBHOOK_IMAGE" .
  docker build -q -t "$FAKE_IMAGE" test/e2e/fakeduckdns
}

dump() {
  echo "::group::Diagnostics"
  set +e
  kubectl get pods,certificates -A -o wide
  kubectl get events -A --sort-by=.lastTimestamp | tail -40
  kubectl get apiservice "v1alpha1.$GROUP" -o yaml
  kubectl -n "$NAMESPACE" logs "deploy/$WEBHOOK" --tail=100
  kubectl -n e2e logs deploy/fake-duckdns --tail=50
  kubectl -n cert-manager logs deploy/cert-manager --tail=50
  echo "::endgroup::"
}

# challenge ACTION DNS_NAME SECRET KEY sends a ChallengePayload to the webhook
# as cert-manager's service account and prints the response.
challenge() {
  jq -n --arg action "$1" --arg dns "$2" --arg secret "$3" --arg key "$4" '{
    apiVersion: "webhook.acme.cert-manager.io/v1alpha1",
    kind: "ChallengePayload",
    request: {
      uid: "e2e", action: $action, type: "dns-01",
      dnsName: $dns, key: $key,
      resolvedFQDN: "_acme-challenge.\($dns).", resolvedZone: "\($dns).",
      resourceNamespace: "cert-manager", allowAmbientCredentials: false,
      config: {apiTokenSecretRef: {name: $secret, key: "token"}}
    }
  }' | kubectl create --raw "/apis/$GROUP/v1alpha1/duckdns" \
    --as=system:serviceaccount:cert-manager:cert-manager -f -
}

# The updates the fake DuckDNS received, oldest first.
updates() {
  kubectl get --raw /api/v1/namespaces/e2e/services/fake-duckdns:http/proxy/updates
}

failures=0
expect() {
  local desc=$1 filter=$2 json=$3
  if jq -e "$filter" >/dev/null 2>&1 <<<"$json"; then
    echo "ok   $desc"
  else
    echo "FAIL $desc"
    jq . <<<"$json" 2>/dev/null || echo "$json"
    failures=$((failures + 1))
  fi
}

run_tests() {
  trap 'rc=$?; [[ $rc -ne 0 ]] && dump; exit $rc' EXIT

  phase "import images"
  # Straight into the node's containerd. `k3d image import` goes through a
  # tools container that can't reach Podman's image store.
  local img
  for img in "$WEBHOOK_IMAGE" "$FAKE_IMAGE"; do
    docker save "$img" | docker exec -i "k3d-$CLUSTER-server-0" ctr -n k8s.io images import - >/dev/null
  done

  phase "deploy fake DuckDNS"
  kubectl apply -f - <<EOF
apiVersion: v1
kind: Namespace
metadata: {name: e2e}
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: fake-duckdns, namespace: e2e}
spec:
  selector: {matchLabels: {app: fake-duckdns}}
  template:
    metadata: {labels: {app: fake-duckdns}}
    spec:
      securityContext: {runAsNonRoot: true}
      containers:
        - name: fake-duckdns
          image: $FAKE_IMAGE
          imagePullPolicy: Never
          args: [--token=$GOOD_TOKEN]
          ports: [{name: http, containerPort: 8080}]
          readinessProbe: {httpGet: {path: /updates, port: http}}
---
apiVersion: v1
kind: Service
metadata: {name: fake-duckdns, namespace: e2e}
spec:
  selector: {app: fake-duckdns}
  ports: [{name: http, port: 80, targetPort: http}]
EOF
  # The chart's Role lets the webhook read only TOKEN_SECRET.
  local secret
  for secret in "$TOKEN_SECRET" other-token; do
    kubectl -n cert-manager create secret generic "$secret" --from-literal=token="$GOOD_TOKEN" \
      --dry-run=client -o yaml | kubectl apply -f -
  done

  phase "install the chart"
  helm upgrade --install duckdns charts/cert-manager-duckdns-webhook \
    --namespace "$NAMESPACE" --create-namespace \
    --set groupName="$GROUP" \
    --set fullnameOverride="$WEBHOOK" \
    --set image.repository="${WEBHOOK_IMAGE%:*}" \
    --set image.tag="${WEBHOOK_IMAGE##*:}" \
    --set image.pullPolicy=Never \
    --set token.existingSecretName="$TOKEN_SECRET" \
    --wait --timeout 3m
  kubectl -n "$NAMESPACE" set env "deploy/$WEBHOOK" \
    DUCKDNS_UPDATE_URL=http://fake-duckdns.e2e.svc.cluster.local/update
  kubectl -n "$NAMESPACE" rollout status "deploy/$WEBHOOK" --timeout=2m
  kubectl -n e2e rollout status deploy/fake-duckdns --timeout=2m

  phase "wait for the APIService"
  kubectl wait --for=condition=Available "apiservice/v1alpha1.$GROUP" --timeout=2m
  kubectl get --raw "/apis/$GROUP/v1alpha1" >/dev/null

  phase "checks"
  local resp before
  resp=$(challenge Present e2e.duckdns.org "$TOKEN_SECRET" KEY-1)
  expect "Present succeeds" '.response.success == true' "$resp"
  expect "Present sets the TXT record" \
    ".[-1] == {domains: \"e2e\", txt: \"KEY-1\", clear: \"\", token: \"$GOOD_TOKEN\"}" "$(updates)"

  resp=$(challenge CleanUp e2e.duckdns.org "$TOKEN_SECRET" KEY-1)
  expect "CleanUp succeeds" '.response.success == true' "$resp"
  expect "CleanUp clears the TXT record" \
    ".[-1] == {domains: \"e2e\", txt: \"\", clear: \"true\", token: \"$GOOD_TOKEN\"}" "$(updates)"

  resp=$(challenge Present rejected.duckdns.org "$TOKEN_SECRET" KEY-2)
  expect "a KO from DuckDNS fails the challenge" \
    '.response.success != true and (.response.status.message | contains("DuckDNS rejected"))' "$resp"

  before=$(updates | jq length)
  resp=$(challenge Present e2e.duckdns.org other-token KEY-3)
  expect "a secret the Role doesn't cover fails the challenge" \
    '.response.success != true and (.response.status.message | test("forbidden"))' "$resp"
  expect "... without calling DuckDNS" "length == $before" "$(updates)"

  if kubectl -n "$NAMESPACE" logs "deploy/$WEBHOOK" | grep -q "$GOOD_TOKEN"; then
    echo "FAIL the webhook's logs contain the token"
    failures=$((failures + 1))
  else
    echo "ok   the webhook's logs don't contain the token"
  fi

  phase "done"
  if ((failures > 0)); then
    echo "$failures check(s) failed" >&2
    return 1
  fi
}

[[ $# -gt 0 ]] || { sed -n '2,15p' "$0"; exit 2; }
for tool in docker k3d helm kubectl jq; do
  command -v "$tool" >/dev/null || { echo "$tool is not installed" >&2; exit 1; }
done
for cmd in "$@"; do
  case $cmd in
    preload) preload ;;
    cluster) cluster ;;
    build) build ;;
    test) run_tests ;;
    delete) k3d cluster delete "$CLUSTER" ;;
    all) preload; cluster; build; run_tests ;;
    *) echo "unknown command: $cmd" >&2; exit 2 ;;
  esac
done
