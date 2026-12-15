# 11 - Bonus: blue-green with Argo Rollouts on an agent app

*Acronyms: CR = Custom Resource, RBAC = Role-Based Access Control, UI = User Interface.*

An agent app on sno2 deploys argodemo as an Argo **Rollout** (blue-green) instead of a Deployment. Changing its
color starts the new version behind a **preview** Route; users keep the old color until you **promote**, from the
hub UI.

```
 hub (sno1)                                   spoke (sno2), ns argodemo-rollout
 Application argodemo-rollout-sno2  ── agent ──►  RolloutManager  -> argo-rollouts controller (this namespace only)
   (root-bonus child) path in Git: blue|green      Rollout argodemo (blueGreen, autoPromotionEnabled: false)
   UI: Rollout -> Resume  ── resource proxy ──►     Service/Route argodemo          active: what users see
                              (as the agent SA)     Service/Route argodemo-preview  the new version, before promote
```

```bash
source ./env.sh
export SPOKE=sno2
```

## 1. Namespace-scoped Rollouts on the spoke

The operator runs Argo Rollouts **cluster-scoped** by default (one controller per cluster). This lab puts the
controller **inside the app**: a namespace-scoped `RolloutManager` in the app namespace, deployed by the app
itself. Nothing is installed cluster-wide, and deleting the app removes the controller too.

That mode is off by default. Turn it on in the spoke Subscription (the operator restarts, Argo CD keeps running):

```bash
oc --context $SPOKE -n openshift-gitops-operator patch subscriptions.operators.coreos.com openshift-gitops-operator \
  --type json -p '[{"op":"add","path":"/spec/config/env/-","value":{"name":"NAMESPACE_SCOPED_ARGO_ROLLOUTS","value":"true"}}]'
oc --context $SPOKE -n openshift-gitops-operator get subscriptions.operators.coreos.com openshift-gitops-operator \
  -o jsonpath='{.spec.config.env[*].name}{"\n"}'
# DISABLE_DEFAULT_ARGOCD_INSTANCE ARGOCD_CLUSTER_CONFIG_NAMESPACES NAMESPACE_SCOPED_ARGO_ROLLOUTS
oc --context $SPOKE -n openshift-gitops-operator rollout status deploy/openshift-gitops-operator-controller-manager
```

Without it, the `RolloutManager` stays in `Failure`: *"there may not exist any namespace-scoped
RolloutManagers"*, and the Rollout gets no pods.

## 2. Let the hub act on Rollouts (agent RBAC)

The hub reads and changes the live resources of an agent app through the principal resource proxy, **as the agent
service account** on the spoke (`argocd-agent-agent`). Reading Rollouts comes with the `view` binding of
[module 03](03-spoke-agent.md) step 6 (without it: no live Rollout in the UI, `cannot get resource "rollouts"` in
the agent log). Rollout actions (Resume, Abort, Promote-Full) **patch** the Rollout: without more RBAC they fail
with `403`.

[`manifests/bonus/rollouts-agent-rbac.yaml`](../manifests/bonus/rollouts-agent-rbac.yaml) adds `patch` on
Rollouts, in a separate ClusterRole: the operator would revert a change to its own.

```bash
oc --context $SPOKE apply -f manifests/bonus/rollouts-agent-rbac.yaml
oc --context $SPOKE auth can-i patch rollouts.argoproj.io -n argodemo-rollout \
  --as system:serviceaccount:argocd:argocd-agent-agent
# yes
```

## 3. The workload

[`workloads/argodemo-rollout/`](../workloads/argodemo-rollout/): same app, same overlays (`blue`, `green`, `red`), but

| File | What |
|---|---|
| `rolloutmanager.yaml` | namespace-scoped Rollouts controller, sync wave `-1` (before the Rollout) |
| `rollout.yaml` | the Deployment pod template, as a `Rollout`, `blueGreen`, `autoPromotionEnabled: false` |
| `services.yaml`, `routes.yaml` | `argodemo` (active) and `argodemo-preview` |
| `kustomizeconfig.yaml` | teaches kustomize the `Rollout` kind (below) |

kustomize rewrites the generated ConfigMap name (`argodemo-<hash>`) and the image only in kinds it knows. Without
`kustomizeconfig.yaml` the Rollout keeps `configMapRef: argodemo`, which does not exist, and a color change does
not start a new version.

```bash
oc kustomize workloads/argodemo-rollout/overlays/green | grep -E 'name: argodemo-[a-z0-9]{10}|image:'
# name: argodemo-<hash>      (ConfigMap, and the same name in the Rollout)
# image: quay.io/rh_ee_mmayeras/argodemo:1.0.0
```

The spoke Argo CD can create Rollouts and RolloutManagers: the operator's Role in `managed-by` namespaces
allows it.

## 4. The app

[`gitops-bonus/sno2/argodemo-rollout.yaml`](../gitops-bonus/sno2/argodemo-rollout.yaml): an agent app (label,
project `agent-apps`, destination `sno2-agent`). It is in Git like every app of the lab, so its overlay (the color)
is too, but **not** under `gitops/`: the lab's root app would create it for everyone, and without steps 1-2 its
`RolloutManager` stays in `Failure` with no pods.

A second app of apps, `root-bonus`
([`manifests/bonus/root-bonus.yaml.tpl`](../manifests/bonus/root-bonus.yaml.tpl)), reads `gitops-bonus/`. Create it
once, now that steps 1-2 are done:

```bash
envsubst < manifests/bonus/root-bonus.yaml.tpl | oc --context $HUB apply -f -
oc --context $HUB -n argocd get applications.argoproj.io root-bonus argodemo-rollout-sno2
# root-bonus              Synced   Healthy
# argodemo-rollout-sno2   Synced   Progressing    (Healthy within a minute)
oc --context $SPOKE -n argodemo-rollout get rolloutmanager argo-rollouts -w
# argo-rollouts   ...   (Ctrl+C when .status.phase is Available, check below)
oc --context $SPOKE -n argodemo-rollout get rolloutmanager argo-rollouts -o jsonpath='{.status.phase}{"\n"}'
# Available
oc --context $SPOKE -n argodemo-rollout get rollout argodemo -o jsonpath='{.status.phase}{"\n"}'
# Healthy
oc --context $HUB -n argocd get applications.argoproj.io argodemo-rollout-sno2
# argodemo-rollout-sno2   Synced   Healthy
```

Both Routes show blue. The controller added a `rollouts-pod-template-hash` to each Service selector, both point to
the same pods for now:

```bash
for r in argodemo argodemo-preview; do
  oc --context $SPOKE -n argodemo-rollout get route $r -o jsonpath='https://{.spec.host}{"\n"}'
done
oc --context $SPOKE -n argodemo-rollout get svc argodemo argodemo-preview -o custom-columns='SVC:.metadata.name,SELECTOR:.spec.selector'
```

## 5. New version: green, in preview

A Git change, like any app of the lab. In [`gitops-bonus/sno2/argodemo-rollout.yaml`](../gitops-bonus/sno2/argodemo-rollout.yaml):

```yaml
    path: workloads/argodemo-rollout/overlays/green      # was overlays/blue
```

```bash
git commit -am "argodemo-rollout-sno2: green" && git push
oc --context $HUB -n argocd annotate applications.argoproj.io root-bonus argocd.argoproj.io/refresh=normal --overwrite
oc --context $SPOKE -n argodemo-rollout get rollout argodemo -o jsonpath='{.status.phase} {.status.message}{"\n"}'
# Paused BlueGreenPause
oc --context $SPOKE -n argodemo-rollout get pods -l app=argodemo
# two pods: the blue one (active) and the green one (preview)
oc --context $HUB -n argocd get applications.argoproj.io argodemo-rollout-sno2
# argodemo-rollout-sno2   Synced   Suspended
```

`argodemo` is still blue, `argodemo-preview` is green. The hub shows the app **Suspended**: Argo CD health for a
paused Rollout. Git says green, the Rollout has deployed green: the app stays `Synced`. What waits is the traffic
switch, a human decision, not in Git.

## 6. Promote from the hub UI

In the UI, open `argodemo-rollout-sno2`, click the `argodemo` **Rollout**, then the menu: **Resume** (the
`resume` action). The action goes hub -> principal -> agent, and is applied on sno2 as the agent service account
(step 2).

```bash
oc --context $SPOKE -n argodemo-rollout get rollout argodemo -o jsonpath='{.status.phase}{"\n"}'
# Healthy
```

`argodemo` turns green. The blue pod is removed 30 s later (`scaleDownDelaySeconds`). The app is back to
`Synced` / `Healthy` on the hub.

Other actions in the same menu: `abort` (back to the stable version while paused), `promote-full`, `restart`.

Go back to blue the same way (Git: `overlays/blue`, push, refresh, then Resume).

To promote without a human, set `autoPromotionEnabled: true` (or add an `AnalysisTemplate`): then there is no pause.

## 7. Clean up

`root-bonus` first (otherwise its selfHeal recreates the child), then the app: its finalizer deletes the workloads,
Rollouts controller included. `root-bonus` has no finalizer, deleting it leaves its child alone.

```bash
oc --context $HUB -n argocd delete applications.argoproj.io root-bonus
oc --context $HUB -n argocd delete applications.argoproj.io argodemo-rollout-sno2
oc --context $SPOKE delete namespace argodemo-rollout --ignore-not-found
oc --context $SPOKE delete -f manifests/bonus/rollouts-agent-rbac.yaml
oc --context $SPOKE -n openshift-gitops-operator patch subscriptions.operators.coreos.com openshift-gitops-operator \
  --type json -p '[{"op":"remove","path":"/spec/config/env/2"}]'      # check first: index 2 = NAMESPACE_SCOPED_ARGO_ROLLOUTS
```

## Checkpoint

- [ ] `RolloutManager` `Available` in `argodemo-rollout` on sno2, controller pod in the same namespace
- [ ] Green change: Rollout `Paused`, preview Route green, active Route blue, app `Suspended` on the hub
- [ ] Rollout actions listed in the hub UI (none listed: step 2 missing)
- [ ] Resume from the hub: active Route green, app `Synced` / `Healthy`
