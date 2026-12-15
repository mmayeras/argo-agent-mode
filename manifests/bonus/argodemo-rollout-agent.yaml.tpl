# Agent (pull) app: argodemo as a blue-green Argo Rollout on sno2 (labs/11-bonus-rollouts.md).
# Created by hand, not by the root app: you change its overlay with "oc patch" on the hub.
# ${GIT_REPO} and ${GIT_BRANCH} from env.sh.
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: argodemo-rollout-sno2
  namespace: argocd
  finalizers:
    - resources-finalizer.argocd.argoproj.io
  labels:
    argocd-agent: "true"
spec:
  project: agent-apps
  source:
    repoURL: ${GIT_REPO}
    targetRevision: ${GIT_BRANCH}
    path: workloads/argodemo-rollout/overlays/blue
  destination:
    name: sno2-agent
    namespace: argodemo-rollout
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
    managedNamespaceMetadata:
      labels:
        argocd.argoproj.io/managed-by: argocd
    retry:
      limit: 5
      backoff:
        duration: 10s
        factor: 2
        maxDuration: 2m
