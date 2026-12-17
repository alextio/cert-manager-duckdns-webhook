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

# Releasing the image

The image is built and published by `.github/workflows/release.yml`. Don't
push it by hand. To release version `1.2.3`:

1. Set `appVersion: "1.2.3"` in `charts/cert-manager-duckdns-webhook/Chart.yaml`
   (and bump the chart's `version`), so the chart deploys the new image.
2. Tag the commit and push the tag:
    ```shell
    git tag v1.2.3
    git push origin v1.2.3
    ```

The workflow builds `linux/amd64` and `linux/arm64`, runs each once, and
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
