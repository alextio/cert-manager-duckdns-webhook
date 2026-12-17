<p align="center">
  <img src="https://raw.githubusercontent.com/cert-manager/cert-manager/d53c0b9270f8cd90d908460d69502694e1838f5f/logo/logo-small.png" height="256" width="256" alt="cert-manager project logo" />
  &nbsp;
  <img src="https://raw.githubusercontent.com/linuxserver/docker-templates/master/linuxserver.io/img/duckdns.png" height="256" width="256" alt="DuckDNS project logo" />
</p>

# DuckDNS Webhook for cert-manager

This WebHook solves the DNS01 challenge to prove ownership of DuckDNS domains.

## How to use it
1. Add the repository
   ```shell
   helm repo add duckdns-webhook https://alextio.github.io/cert-manager-duckdns-webhook
   ```
2. Create a secret holding your DuckDNS token, in cert-manager's namespace:
   ```shell
   kubectl create secret generic duckdns-token \
     --namespace cert-manager \
     --from-literal=token=<your DuckDNS token>
   ```
3. Create a values.yaml file with the following content:
   ```yaml
    token:
      existingSecretName: duckdns-token
    clusterIssuer:
      email: <your email>
      production:
        create: true
      staging:
        create: true
   ```
   > Setting `token.value: <your DuckDNS token>` instead also works, and the
   > chart then creates the secret for you. Use it only for testing: Helm stores
   > every value in its release secret, so the token ends up there, and in git
   > if your values file lives there (for example, with Argo CD or Flux).
4. Install the chart:
   ```shell
   helm install cert-manager-duckdns-webhook duckdns-webhook/cert-manager-duckdns-webhook -f values.yaml
   ```
5. Add the following annotation to the ingress you want to generate a certificate for:
   ```yaml
   cert-manager.io/cluster-issuer: duckdns-letsencrypt-prod
   ```
6. Wait for it to finish


## Image

The chart deploys `ghcr.io/alextio/cert-manager-duckdns-webhook`, tagged
with the chart's `appVersion` (never `latest`). Each version is built from a
`v*` git tag by `.github/workflows/release.yml`, for `linux/amd64` and
`linux/arm64`. It is signed with cosign and carries an SBOM and build
provenance, so you can check that an image came from this repository:

```shell
IMAGE=ghcr.io/alextio/cert-manager-duckdns-webhook:1.1.0
gh attestation verify "oci://$IMAGE" -R alextio/cert-manager-duckdns-webhook
cosign verify "$IMAGE" \
  --certificate-identity-regexp '^https://github.com/alextio/cert-manager-duckdns-webhook/.github/workflows/release.yml@refs/tags/v' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Upgrading from csp33/cert-manager-duckdns-webhook

This is a maintained fork. Chart 1.2.0 switches from the
`csp33/cert-manager-duckdns-webhook` image on Docker Hub (last built in 2024)
to the image above. It also fixes a bug in that image: removing the challenge
record sent DuckDNS an update without a `txt` value, which DuckDNS applies to
the IP address, so **every certificate issued or renewed cleared your
domain's IP** and left the TXT record behind. If you used the old image,
check your domain's IP on duckdns.org.

To upgrade, add the repository above and run `helm upgrade` with the same
values.

## Availability

The chart registers the webhook as an aggregated API (an `APIService`), the
same mechanism metrics-server uses. While no webhook pod is ready, the API
server can't serve discovery for that API group, and that affects the whole
cluster, not just certificates:

- namespaces stay in `Terminating`, because deleting one needs the full list
  of API types;
- Helm and Argo CD syncs can fail with `unable to retrieve the complete list
  of server APIs`;
- `kubectl` prints `couldn't get resource list` warnings.

Upgrades are safe: the new pod starts before the old one stops. Gaps come from
crashes, node drains and node failures. On a cluster with more than one node,
run two replicas so one keeps serving:

```yaml
replicaCount: 2
```

On a single-node cluster, a second replica covers crashes only. If the node
goes down, so does the API server.

If the webhook is gone for good, delete its APIService to restore discovery:

```shell
kubectl delete apiservice v1alpha1.<groupName>
```

## Acknowledgments

- Forked from [csp33/cert-manager-duckdns-webhook](https://github.com/csp33/cert-manager-duckdns-webhook).
- Inspired by [the wonderful ebrianne's job](https://github.com/ebrianne/cert-manager-webhook-duckdns).
