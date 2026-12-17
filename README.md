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
   helm repo add csp33 https://csp33.github.io/cert-manager-duckdns-webhook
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
   helm install cert-manager-duckdns-webhook csp33/cert-manager-duckdns-webhook -f values.yaml
   ```
5. Add the following annotation to the ingress you want to generate a certificate for:
   ```yaml
   cert-manager.io/cluster-issuer: duckdns-letsencrypt-prod
   ```
6. Wait for it to finish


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

- Inspired by [the wonderful ebrianne's job](https://github.com/ebrianne/cert-manager-webhook-duckdns).


[Repository Link](https://github.com/csp33/cert-manager-duckdns-webhook)