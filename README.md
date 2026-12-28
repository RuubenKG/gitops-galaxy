# GitOps Galaxy

A GitOps deployment platform for a two-component web application, built on Helm,
ArgoCD, ArgoCD Image Updater, Jenkins and HashiCorp Vault, running on Minikube.

The application is a FastAPI backend serving system diagnostics and an nginx
frontend that renders them. Three environments — `dev`, `staging` and `prod` —
are deployed from a single Helm chart with per-environment values, and every
change to the cluster arrives through Git.

---

## Table of contents

- [The core idea](#the-core-idea)
- [Architecture](#architecture)
- [Repository layout](#repository-layout)
- [Prerequisites](#prerequisites)
- [Setup](#setup)
- [Usage](#usage)
- [Design decisions](#design-decisions)
- [Known limitations](#known-limitations)
- [Troubleshooting](#troubleshooting)

---

## The core idea

Most CI/CD pipelines **push**: the pipeline holds cluster credentials and runs
`kubectl apply` or `helm upgrade` against the cluster.

This project **pulls**. Jenkins has no permission to deploy anything. It builds
images, pushes them to a registry, and commits to Git. ArgoCD watches Git and
reconciles the cluster toward whatever Git says. The only thing that changes the
cluster is ArgoCD.

```
  developer ──commit──►  Git (Gitea)  ◄──commit── Jenkins (promotions)
                             │        ◄──commit── Image Updater (dev tags)
                             │
                    ArgoCD polls & reconciles
                             │
                             ▼
                      Kubernetes cluster
                             ▲
                             │ pulls images
                       Docker Hub
```

Three consequences worth noticing:

- **Git is the audit log.** Every deployment is a commit, including the ones a
  machine made.
- **Rollback is `git revert`.** An imperative `kubectl rollout undo` would be
  reverted within a minute by ArgoCD's self-healing, because Git would still be
  asking for the broken version.
- **Drift is corrected automatically.** Scale a Deployment by hand and it
  returns to the declared value.

---

## Architecture

### Namespaces

| Namespace | Contents |
|---|---|
| `dev` / `staging` / `prod` | One release of the application chart each |
| `database` | PostgreSQL (Bitnami chart) |
| `argocd` | ArgoCD and ArgoCD Image Updater |
| `cicd` | Jenkins |
| `vault` | HashiCorp Vault |
| `external-secrets` | External Secrets Operator |

### Who deploys what

| Actor | Writes to | Scope |
|---|---|---|
| **ArgoCD** | the cluster | the only component with deploy rights |
| **Image Updater** | `environments/dev/values.yaml` | dev image tags only |
| **Jenkins** | `environments/{staging,prod}/values.yaml` | promotions only |
| **You** | anything | via commits |

Image Updater owns dev; Jenkins owns promotion to staging and prod. They never
write the same file, so they cannot conflict.

### Application flow

```
Ingress (nginx)
   └── / ──► frontend Service :80
              └── nginx serves static assets
                  └── /api/* ──► backend Service :3000
                                    └── FastAPI (/api/info, /health, /metrics)
```

The frontend proxies `/api` internally, so the browser only ever talks to one
origin and no CORS handling is needed.

---

## Repository layout

```
.
├── app/
│   ├── backend/              FastAPI application + Dockerfile
│   └── frontend/             static assets + Dockerfile
├── helm/gitops-galaxy/       the application chart
│   ├── Chart.yaml
│   ├── values.yaml           defaults for every environment
│   └── templates/            13 templates (see below)
├── environments/
│   ├── dev/values.yaml       per-environment overrides
│   ├── staging/values.yaml
│   └── prod/values.yaml
├── argocd/
│   ├── values-argocd.yaml    ArgoCD install values, incl. RBAC
│   ├── project.yaml          AppProject (security boundary)
│   ├── apps/                 one Application per environment + database
│   ├── image-updater-*.yaml  Image Updater config and CR
│   ├── install.sh            installs ArgoCD
│   ├── repo-secret.sh        registers the Git repository
│   └── bootstrap.sh          applies the project and Applications
├── vault/
│   ├── setup-vault.sh        installs Vault + External Secrets Operator
│   ├── cluster-secret-store.yaml
│   └── database-externalsecret.yaml
├── docker/jenkins/           custom Jenkins image (docker, kubectl, argocd, trivy)
├── k8s/cicd/jenkins.yaml     Jenkins deployment and read-only RBAC
├── scripts/                  helper scripts
└── Jenkinsfile               the CI/CD pipeline
```

### Chart templates

| Template | Purpose |
|---|---|
| `_helpers.tpl` | naming and label helpers |
| `backend-deployment.yaml`, `backend-service.yaml` | the API |
| `frontend-deployment.yaml`, `frontend-service.yaml` | the web tier |
| `frontend-nginx-configmap.yaml` | nginx config, templated per namespace |
| `frontend-hpa.yaml` | autoscaling (staging and prod only) |
| `ingress.yaml` | external access |
| `network-policies.yaml` | default-deny plus explicit allows |
| `resourcequota.yaml` | per-namespace resource ceiling |
| `db-test-job.yaml` | database connectivity check (PostSync hook) |
| `external-secret.yaml` | pulls the DB password from Vault |
| `NOTES.txt` | post-install summary |

---

## Prerequisites

- Minikube with the Docker driver, **4 CPU / 8 GB minimum**
- `kubectl`, `helm` 3.x, `argocd` CLI, `docker`, `git`
- A Docker Hub account (images are public)
- A Git repository and an access token with **write** scope

Credentials live in `~/gitops-galaxy.env`, outside the repository:

```bash
DOCKERHUB_USER=oronoto
DOCKERHUB_TOKEN=...
GIT_REPO_URL=https://gitea.kood.tech/ruubenkangur/gitops-galaxy.git
GIT_USER=ruubenkangur
GIT_TOKEN=...
```

---

## Setup

Run from the repository root, one step at a time.

### 1. Cluster

```bash
minikube start --cpus=4 --memory=8192 --driver=docker
minikube addons enable ingress
minikube addons enable metrics-server
minikube ip
```

If `minikube ip` is not `192.168.49.2`, update `ingress.host` in the three
files under `environments/`.

### 2. Application images

```bash
docker login -u oronoto
./scripts/release.sh 1.0.0 both
```

### 3. ArgoCD

```bash
./argocd/install.sh
./argocd/repo-secret.sh
./argocd/bootstrap.sh
```

The first script prints the initial admin password. The second registers the
repository using the token from your env file. The third applies the AppProject
and the three environment Applications.

### 4. Database

```bash
kubectl apply -f argocd/apps/database.yaml
```

### 5. Vault and External Secrets

```bash
./vault/setup-vault.sh
```

Note the API version it reports (`v1` or `v1beta1`) and make sure
`externalSecrets.apiVersion` in `helm/gitops-galaxy/values.yaml` matches.

### 6. Image Updater

```bash
argocd login localhost:8081 --username admin --insecure
./argocd/install-image-updater.sh
kubectl apply -f argocd/image-updater-cr.yaml
kubectl apply -f argocd/apps/galaxy-dev.yaml
```

### 7. Jenkins

```bash
./scripts/jenkins-setup.sh
```

Then in the Jenkins UI at `http://localhost:8082`, add three credentials with
these exact IDs:

| ID | Kind | Value |
|---|---|---|
| `dockerhub-creds` | Username with password | Docker Hub user + token |
| `gitea-creds` | Username with password | Git user + token |
| `argocd-token` | Secret text | `argocd account generate-token --account image-updater` |

Create a Pipeline job named `gitops-galaxy`, set it to **Pipeline script from
SCM**, point it at this repository on `main`, script path `Jenkinsfile`.

### 8. Access

```bash
./scripts/portforward.sh
```

| Service | URL |
|---|---|
| Application (dev) | http://dev.192.168.49.2.nip.io:8080/ |
| Application (staging) | http://staging.192.168.49.2.nip.io:8080/ |
| Application (prod) | http://prod.192.168.49.2.nip.io:8080/ |
| ArgoCD | http://localhost:8081/ |
| Jenkins | http://localhost:8082/ |

Browser access needs these lines in your hosts file:

```
127.0.0.1 dev.192.168.49.2.nip.io
127.0.0.1 staging.192.168.49.2.nip.io
127.0.0.1 prod.192.168.49.2.nip.io
```

---

## Usage

### Deploying a change

Edit the application, then run the Jenkins job with a new patch version:

```
Build with Parameters → VERSION = 1.0.108 → Build
```

The pipeline builds both images, scans them with Trivy, pushes them, waits for
Image Updater to roll the new tag into dev, smoke-tests dev, then promotes to
staging and prod with verification between each.

### Changing configuration

Configuration changes go through Git, not through Helm:

```bash
vim environments/dev/values.yaml
git commit -am "Scale dev backend to 2 replicas"
git push
```

ArgoCD applies it within a minute. To see it immediately:

```bash
argocd app get galaxy-dev --refresh
```

> **Do not run `helm upgrade` against `dev`, `staging` or `prod`.** ArgoCD's
> self-healing will revert it. That is the system working correctly.

### Rolling back

```bash
git revert <commit>
git push
```

The pipeline does this automatically when a stage fails: it finds its own
promotion commits by build number, reverts them, and re-syncs.

### Useful commands

```bash
kubectl get applications -n argocd                    # all four apps
argocd app get galaxy-dev                             # detail for one
kubectl get externalsecret -A                         # Vault sync status
kubectl logs -n argocd -l app.kubernetes.io/name=argocd-image-updater -f
kubectl logs -n dev job/galaxy-dev-gitops-galaxy-db-test
grep -n "tag:" environments/*/values.yaml             # what each env runs
```

---

## Design decisions

**Jenkins holds no deploy permissions.** Its Kubernetes RBAC is read-only on
pods, deployments and services in the three application namespaces, used only to
verify what ArgoCD did. Everything that changes the cluster goes through Git.
This is the difference between a push pipeline and a pull pipeline.

**Rollback is `git revert`, not `kubectl rollout undo`.** With `selfHeal: true`,
an imperative rollback is reverted within a minute because Git still declares the
broken version. Reverting the commit changes the desired state, which is the only
durable way to roll back under GitOps.

**Patch-only updates use a semver constraint, not a regex.** The Image Updater
annotation reads `oronoto/gitops-backend:~1.0`, meaning `>=1.0.0, <1.1.0`. A
regex pinning major and minor would behave similarly but breaks the moment the
minor version legitimately changes.

**Image Updater owns dev; Jenkins owns promotion.** Two automated writers in one
repository need disjoint scopes. Image Updater is annotated only on the dev
Application and writes only to `environments/dev/values.yaml`.

**`ignoreDifferences` on `/spec/replicas` applies to staging and prod only.**
Those environments run a HorizontalPodAutoscaler, which legitimately owns the
replica count; without the exclusion, self-healing and the autoscaler would
fight in a loop. Dev has no HPA, so replicas there are Git-owned and manual
scaling is genuine drift that should be reverted.

**The nginx config is templated, not baked into the image.** Release names
differ per environment (`galaxy-dev-...` vs `galaxy-prod-...`), so a hardcoded
backend hostname would not resolve. The ConfigMap is rendered per namespace and
mounted at runtime.

**Replicas are omitted from the Deployment when the HPA is enabled.** Otherwise
the rendered manifest and the autoscaler disagree on every reconciliation.

**The AppProject is a real boundary.** It restricts Applications to this
repository and the Bitnami chart repo, to four namespaces, and to an explicit
list of resource kinds. A malformed Application cannot create a ClusterRole or
deploy into `kube-system`.

**Secrets never enter Git.** Git credentials live in a Kubernetes Secret;
Jenkins credentials live in Jenkins' credential store and are masked in build
logs; the database password lives in Vault and is delivered to each namespace by
the External Secrets Operator.

---

## Known limitations

These are deliberate trade-offs for a local demonstration environment. Each
would be handled differently in production.

**Vault runs in dev mode.** Storage is in memory, there is no unseal process,
and the root token is `root`. A Vault pod restart loses the stored secret and
`./vault/setup-vault.sh` must be re-run. Production would use persistent
storage, auto-unseal, and Kubernetes ServiceAccount authentication rather than a
static token.

**`setup-vault.sh` contains a default password.** `DB_PASSWORD` defaults to
`galaxyDbPass123`. It is the value seeded into Vault on first run and is
overridable (`DB_PASSWORD=... ./vault/setup-vault.sh`). No manifest, chart value
or Application contains a credential — this is the only occurrence in the
repository, and it is a script default rather than deployed configuration.

**The database password cannot be rotated in place.** PostgreSQL stores the
password it was initialised with in its data directory on the PersistentVolume.
Changing the value in Vault would lock the database out. Rotation would require
re-initialising the database or an `ALTER USER` alongside the Vault update.

**Image Updater runs with `force-update: "true"`.** ArgoCD does not populate
`status.summary.images` for this Helm-templated application, so the default
live-image check always concluded the images were not in use. Forcing evaluation
works from the annotation list instead. The semver constraint is still enforced
— the logs show `found 2 from 5 tags eligible for consideration`.

**Jenkins mounts the Docker socket and runs as root.** This gives the Jenkins
container root-equivalent access to the node. It is acceptable in a disposable
local cluster; production would use a rootless builder such as Kaniko or
BuildKit with a dedicated service account.

**Services are reached through `kubectl port-forward`.** Minikube's Docker driver
places the cluster IP on a bridge network inside the WSL2 VM, which is not
routable from the host. The Ingress resources are correctly configured — the
limitation is host-to-cluster networking, not the manifests.

**Trivy reports but does not gate.** Scans run with `--exit-code 0`, so
vulnerabilities are reported without failing the build. The base images carry
known HIGH and CRITICAL CVEs with no fixed versions available; gating would
block every build. Production would gate on a curated severity policy.

---

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| App shows `Unknown` | Git unreachable or manifest error | `argocd app get <app>` and read the condition |
| `ComparisonError` on a template | Helm render failure | `helm template ... --debug` locally |
| Changes revert by themselves | Working as designed | Change Git, not the cluster |
| Image Updater does nothing | Annotations missing or tag outside the constraint | Check its logs for `eligible for consideration` |
| Pipeline: credentials not found | Credential ID mismatch | IDs must be exactly `dockerhub-creds`, `gitea-creds`, `argocd-token` |
| Pipeline: `could not read Username` | Git operation without credentials | Fetch and push both use the credentialed URL |
| `argocd` CLI: token expired | CLI session lifetime | `argocd login localhost:8081 --username admin --insecure` |
| Port-forwards dead after a restart | Expected | `./scripts/portforward.sh` |
| ExternalSecret not syncing | API version mismatch | Match `externalSecrets.apiVersion` to the installed CRD |
| Postgres will not pull | Bitnami image relocation | The chart uses `bitnamilegacy/postgresql` |

---

## Component versions

| Component | Version |
|---|---|
| Kubernetes (Minikube) | 1.35.1 |
| ArgoCD | v3.5.1 (chart 10.4.0) |
| ArgoCD Image Updater | v1.2.2 |
| Helm | 3.21.4 |
| PostgreSQL (Bitnami chart) | 16.2.1 |
| External Secrets Operator | API `v1` |
| Vault | dev mode |
| Jenkins | LTS (JDK 17) |
| Trivy | 0.74.0 |