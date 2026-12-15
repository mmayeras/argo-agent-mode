# Second app of apps, for the bonus modules only (labs/11-bonus-rollouts.md).
# Same as the root app (manifests/hub/root-app.yaml.tpl) but reads gitops-bonus/: outside gitops/, so the lab's
# root app never sees these apps. Created once, after the bonus prerequisites.
# ${GIT_REPO} and ${GIT_BRANCH} come from env.sh, rendered with envsubst.
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: root-bonus
  namespace: argocd
spec:
  project: default
  source:
    repoURL: ${GIT_REPO}
    targetRevision: ${GIT_BRANCH}
    path: gitops-bonus
    directory:
      recurse: true
  destination:
    server: https://kubernetes.default.svc
    namespace: argocd
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
