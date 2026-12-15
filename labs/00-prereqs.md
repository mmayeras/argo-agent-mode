# 00 - Prerequisites

*Acronyms: SNO = Single Node OpenShift, API = Application Programming Interface, MCP = Model Context Protocol.*

## 1. Tools

| Tool | Why |
|---|---|
| `oc` | every command uses `oc --context ...` |
| `argocd-agentctl` **v0.10.x** | agent PKI and agent registration ([releases](https://github.com/argoproj-labs/argocd-agent/releases)) |
| `envsubst` (gettext) | renders the `*.tpl` manifests |
| `curl`, `openssl` | checks |

```bash
oc version --client
argocd-agentctl version
envsubst --version | head -1
```

## 2. Environment

```bash
cp env.example.sh env.sh
source ./env.sh
echo "HUB=$HUB SPOKE=$SPOKE"
# HUB=sno1 SPOKE=sno2
```

Every module starts with `source ./env.sh` in a new shell.

## 3. Contexts

Tokens expire: `oc login` again when a command answers `Unauthorized`.

```bash
for c in sno1 sno2 sno3; do echo "$c -> $(oc --context $c whoami --show-server)"; done
# three different API URLs
```

```bash
for c in sno1 sno2 sno3; do oc --context $c whoami; done
# a user with cluster-admin on each (the lab installs an operator and cluster-scoped RBAC)
```

## 4. No OpenShift GitOps yet

The lab installs a fresh operator with **no default `openshift-gitops` instance**. Do not run it on a cluster
where GitOps is already used.

```bash
for c in sno1 sno2 sno3; do
  oc --context $c get csv -A 2>/dev/null | grep -i gitops || echo "$c: OK, no GitOps"
done
```

## 5. Network

Two paths must be open:

| From | To | Port | Used by |
|---|---|---|---|
| each spoke | hub `*.apps` | 443 | agent -> principal Route (pull) |
| hub | each spoke API | 6443 | hub controller (push) |

Spoke -> hub (throwaway pod on the spoke):

```bash
HUB_APPS=$(oc --context $HUB get ingresses.config.openshift.io cluster -o jsonpath='{.spec.domain}')
oc --context $SPOKE run net-probe -n default --rm -i --restart=Never \
  --image=registry.access.redhat.com/ubi9/ubi-minimal -- \
  curl -sk -o /dev/null -w '%{http_code}\n' "https://console-openshift-console.$HUB_APPS"
# 200 (or 30x). A timeout means the spoke cannot reach the hub routes: fix that first.
```

Hub -> spoke API:

```bash
SPOKE_API=$(oc --context $SPOKE whoami --show-server)
oc --context $HUB run net-probe -n default --rm -i --restart=Never \
  --image=registry.access.redhat.com/ubi9/ubi-minimal -- \
  curl -sk -o /dev/null -w '%{http_code}\n' "$SPOKE_API/version"
# 200 (or 401/403)
```

Run both again with `SPOKE=sno3`.

## 6. The argodemo image

Every app deploys `quay.io/rh_ee_mmayeras/argodemo:1.0.0` ([`app/`](../app/README.md)). It must be public and pullable
from the spokes:

```bash
curl -s https://quay.io/api/v1/repository/rh_ee_mmayeras/argodemo | grep -o '"is_public": *[a-z]*'
# "is_public": true      (401 / "Requires authentication" = private repo: make it public in quay.io)
```

A `podman pull` from your laptop is not a valid check: it uses your own quay.io login, the clusters have none.

Your own build: follow [`app/README.md`](../app/README.md) and change the image in
`workloads/argodemo/base/kustomization.yaml`.

## 7. Optional: OpenShift MCP server, read-write

The [OpenShift MCP server](https://github.com/openshift/openshift-mcp-server) (Model Context Protocol) lets an AI
assistant (Claude Code, Cursor, ...) read and change the three clusters with your `oc` contexts. Skip this section
if you run the lab by hand.

Runtime settings go in a TOML file, not on the command line. Read-write means `read_only = false` and
`disable_destructive = false` (the defaults, written down here so nobody has to guess):

```bash
mkdir -p ~/.config
cat > ~/.config/openshift-mcp-server.toml <<EOT
kubeconfig          = "${KUBECONFIG:-$HOME/.kube/config}"
read_only           = false   # create, update, patch allowed
disable_destructive = false   # delete allowed
toolsets            = ["core", "config", "helm"]
EOT
cat ~/.config/openshift-mcp-server.toml
```

Register it in Claude Code (user scope), with the npm package `kubernetes-mcp-server` (the upstream project the OpenShift server is forked from, same configuration):

```bash
claude mcp add-json openshift "{\"command\":\"npx\",\"args\":[\"-y\",\"kubernetes-mcp-server@latest\",\"--config\",\"$HOME/.config/openshift-mcp-server.toml\"]}" -s user
claude mcp list | grep openshift
# openshift: npx -y kubernetes-mcp-server@latest --config ... - ✔ Connected
```

Without Node.js: `uvx kubernetes-mcp-server@latest --config ...`, or a binary from the
[releases](https://github.com/containers/kubernetes-mcp-server/releases/latest). Other clients take the same
`command` and `args` in their MCP settings.

Check from the assistant: ask it to "list the kubeconfig contexts". It should answer `sno1`, `sno2`, `sno3`. With
several contexts, each tool takes a `context` argument: name the cluster in your requests ("on sno2, ...").

The server acts with your kubeconfig identity, here **cluster-admin**: read-write means the assistant can create,
change and delete anything on the three clusters. `read_only` is a guardrail, not access control: RBAC is. Approve
each tool call, and set `read_only = true` once the lab is done.

## Checkpoint

- [ ] `oc`, `argocd-agentctl` v0.10.x, `envsubst` installed
- [ ] `sno1`, `sno2`, `sno3` reachable, cluster-admin
- [ ] No GitOps operator on any of them
- [ ] sno2 and sno3 reach the hub routes on 443, the hub reaches both spoke APIs on 6443
- [ ] `quay.io/rh_ee_mmayeras/argodemo:1.0.0` pullable
- [ ] Optional: `openshift` MCP server connected, lists the three contexts
