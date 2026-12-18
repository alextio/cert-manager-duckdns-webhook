# Running the test suite

1. Create a domain in DuckDNS.
2. Run the following command.
    ```shell
    export DUCKDNS_DOMAIN=<your-domain> // Example: my-domain for my-domain.duckdns.org
    export DUCKDNS_TOKEN=<your-token>
    ```
3. Run `make test`

`make test` writes the token into `testdata/`. Delete it afterwards with
`rm -rf testdata`.

CI runs the same suite on every push to `main` (the `conformance` job in
`.github/workflows/ci.yml`). It reads `DUCKDNS_TOKEN` (secret) and
`DUCKDNS_DOMAIN` (variable) from the repo's `duckdns-test` environment.

# Running the end-to-end test

`make e2e` creates a k3d cluster, installs cert-manager and the chart, and
sends the webhook DNS01 challenges through the Kubernetes API, the way
cert-manager does. A fake DuckDNS (`test/e2e/fakeduckdns`) stands in for the
real one, so it needs no domain or token and runs on pull requests, forks
included (`.github/workflows/e2e.yml`, for changes to the code, the chart or
the test). It covers what the conformance suite doesn't: the image, the chart,
TLS for the APIService and RBAC.

It needs Docker, [k3d](https://k3d.io), Helm, kubectl and jq. Versions are
pinned in `test/e2e/versions.env`. `make e2e-clean` deletes the cluster.

The webhook sends updates to `DUCKDNS_UPDATE_URL` instead of DuckDNS when it's
set. Only the test sets it.

# Releasing

The image and the chart are released separately, image first, so the chart
never points at an image that doesn't exist yet. Don't build or push either
by hand. To release version `1.2.3`:

1. **Image:** tag a commit on `main` and push the tag:
    ```shell
    git tag -a v1.2.3 origin/main -m v1.2.3
    git push origin refs/tags/v1.2.3
    ```
   Wait for the `Image` workflow to pass.
2. **Chart:** open a PR that sets `appVersion: "1.2.3"` and bumps `version`
   in `charts/cert-manager-duckdns-webhook/Chart.yaml`. Merging it publishes
   the chart: `.github/workflows/chart_release.yml` runs chart-releaser on
   every push to `main`, and a new chart `version` makes it package the
   chart, create a `cert-manager-duckdns-webhook-<version>` GitHub release,
   and add it to the Helm repository index on the `gh-pages` branch (served
   by GitHub Pages).

The `Image` workflow builds `linux/amd64` and `linux/arm64`, runs each once, and
pushes `ghcr.io/alextio/cert-manager-duckdns-webhook:1.2.3`. It never pushes
`latest`. The image is signed with cosign (keyless, using the workflow's
GitHub identity) and carries an SBOM and build provenance.

To check a released image:

```shell
IMAGE=ghcr.io/alextio/cert-manager-duckdns-webhook:1.2.3
cosign verify "$IMAGE" \
  --certificate-identity-regexp '^https://github.com/alextio/cert-manager-duckdns-webhook/.github/workflows/release.yml@refs/tags/v' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
gh attestation verify "oci://$IMAGE" -R alextio/cert-manager-duckdns-webhook
docker buildx imagetools inspect "$IMAGE" --format '{{json .SBOM}}'
```

To build locally (single platform, nothing pushed):

```shell
docker build -t cert-manager-duckdns-webhook:dev .
```
