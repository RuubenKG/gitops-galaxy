# Reviewer guide

A copy-paste checklist for verifying this project. Written for reviewers who
have not worked with Kubernetes before — every command comes with a plain
explanation of what it does and what you should see.

You do not need to understand Kubernetes to complete this review. Run the
commands in order, compare the output to what is described, and tick the boxes.

---

## What this project is, in one paragraph

A small web application (a status dashboard) is deployed three times — into
`dev`, `staging` and `prod` — on a local Kubernetes cluster. The point of the
project is not the application; it is **how it gets deployed**. Nothing is
deployed by hand. A tool called **ArgoCD** watches the Git repository and
continuously makes the cluster match whatever the repository says. A **Jenkins**
pipeline builds new versions and writes to Git; it has no permission to touch
the cluster at all. This pattern is called **GitOps**.

Some vocabulary you will see in the output:

| Term | What it means here |
|---|---|
| **cluster** | The local Kubernetes installation (Minikube) |
| **namespace** | A folder-like partition inside the cluster (`dev`, `prod`, …) |
| **pod** | A running container |
| **deployment** | A managed set of identical pods |
| **service** | A stable internal address for reaching pods |
| **Synced** | The cluster matches Git |
| **Healthy** | Everything is running correctly |

---

## Before you start

Ask the submitter to run these two commands. The cluster must be running and
the web interfaces must be reachable.

```bash
minikube status
```
```bash
./scripts/portforward.sh
```

You should then be able to open:

| What | Address | Login |
|---|---|---|
| The application (dev) | http://dev.192.168.49.2.nip.io:8080/ | — |
| The application (staging) | http://staging.192.168.49.2.nip.io:8080/ | — |
| The application (prod) | http://prod.192.168.49.2.nip.io:8080/ | — |
| ArgoCD (the deployment tool) | http://localhost:8081/ | `admin` + password below |
| Jenkins (the build pipeline) | http://localhost:8082/ | — |

ArgoCD password:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
```

> **Note on the browser URLs:** these use a port-forward rather than direct
> access. This is a limitation of running Kubernetes inside WSL2 on Windows —
> the cluster's internal network is not reachable from the host. The routing
> configuration itself is correct and is verified in section 9.

---

## Two-minute sanity check

Run this first. If it all looks right, the project is fundamentally working and
the rest of the review is confirming details.

```bash
kubectl get applications -n argocd
```

**Expect four rows, all saying `Synced` and `Healthy`:**

```
NAME             SYNC STATUS   HEALTH STATUS
database         Synced        Healthy
galaxy-dev       Synced        Healthy
galaxy-prod      Synced        Healthy
galaxy-staging   Synced        Healthy
```

`Synced` means the cluster matches the Git repository. `Healthy` means
everything is running.

```bash
kubectl get pods -A | grep -v kube-system
```

**Expect:** a list of running containers across `dev`, `staging`, `prod`,
`database`, `argocd`, `cicd`, `vault` and `external-secrets`. Everything should
say `Running` or `Completed`. `Completed` is normal for one-off jobs.

Now open the three application URLs in a browser. All three should show the same
dashboard with live CPU and memory numbers.

- [ ] Four applications, all Synced and Healthy
- [ ] All pods Running or Completed
- [ ] All three environment URLs load

---

## 1. The database

**What is being checked:** the database was installed from a ready-made package
(a "Helm chart") rather than hand-written, and its data is stored on a disk that
survives restarts.

```bash
kubectl get pods,pvc -n database
```

**Expect:** one pod named `database-postgresql-0` that says `Running`, and one
line starting with `persistentvolumeclaim` that says `Bound` with `2Gi`.

`Bound` means a 2GB disk is attached. That is what makes the data survive.

- [ ] Database pod is Running
- [ ] A 2Gi storage claim is Bound

### The connection test

**What is being checked:** something actually connects to the database and uses
it, rather than just assuming it works.

```bash
kubectl logs -n dev job/galaxy-dev-gitops-galaxy-db-test
```

**Expect** output ending with:

```
SUCCESS: database connection and basic operations verified.
```

Above that you will see it create a table, insert a row, and read rows back. The
`release` column shows which environment wrote each row — you should see
`galaxy-dev`, `galaxy-staging` and `galaxy-prod` mixed together, proving all
three environments share one database.

- [ ] The log ends with SUCCESS
- [ ] Rows from more than one environment are visible

### Data survives a restart

**What is being checked:** if the database container is destroyed, the data is
still there afterwards.

Note the age of the storage:

```bash
kubectl get pvc -n database
```

Write a row (this opens a database prompt):

```bash
kubectl exec -it -n database database-postgresql-0 -- env PGPASSWORD=galaxyDbPass123 psql -U postgres -d postgres
```

At the `postgres=#` prompt, paste these three lines one at a time:

```sql
INSERT INTO persistence_demo (note) VALUES ('written by the reviewer');
SELECT * FROM persistence_demo;
\q
```

The last one exits. Now destroy the database container:

```bash
kubectl delete pod -n database database-postgresql-0
```

Wait about 30 seconds, then check it came back:

```bash
kubectl get pods -n database
```

**Expect:** `Running` again, with an `AGE` of well under a minute — this is a
brand new container.

Now check the data:

```bash
kubectl exec -n database database-postgresql-0 -- env PGPASSWORD=galaxyDbPass123 psql -U postgres -d postgres -c "SELECT * FROM persistence_demo;"
```

**Expect:** your row is still there.

```bash
kubectl get pvc -n database
```

**Expect:** the storage `AGE` did **not** reset — it is still hours or days old.

> New container, old disk, data intact. That is what persistent storage means.

- [ ] The row written before deletion is still there afterwards
- [ ] The pod's age reset but the storage's age did not

---

## 2. The application package (Helm chart)

**What is being checked:** the application is packaged as a reusable template
rather than copy-pasted configuration files.

```bash
ls helm/gitops-galaxy/ helm/gitops-galaxy/templates/
```

**Expect:** `Chart.yaml`, `values.yaml`, and a `templates` folder containing
around 13 files including `_helpers.tpl`.

```bash
helm template galaxy-dev helm/gitops-galaxy -f environments/dev/values.yaml | grep "^kind:" | sort | uniq -c
```

This renders the template into finished configuration and counts the object
types.

**Expect:** a list including `Deployment` (2), `Service` (2), `ConfigMap`,
`Ingress`, `NetworkPolicy` (3), `ResourceQuota`, `Job`.

- [ ] Standard chart structure present
- [ ] Rendering produces Deployments, Services and ConfigMaps

### One template, three different environments

**What is being checked:** the same template produces genuinely different
configuration per environment.

```bash
grep -n "replicas:" environments/dev/values.yaml environments/staging/values.yaml environments/prod/values.yaml
```

**Expect:** different numbers — dev is smallest, prod is largest.

Confirm the cluster actually reflects that:

```bash
kubectl get deployment -n dev; kubectl get deployment -n staging; kubectl get deployment -n prod
```

**Expect:** the `READY` column shows more copies running in prod than in dev.

Check an environment variable differs:

```bash
kubectl exec -n dev deploy/galaxy-dev-gitops-galaxy-backend -- printenv ENVIRONMENT
```
```bash
kubectl exec -n prod deploy/galaxy-prod-gitops-galaxy-backend -- printenv ENVIRONMENT
```

**Expect:** `development` and `production`.

Check resource limits differ:

```bash
kubectl get deploy -n dev galaxy-dev-gitops-galaxy-backend -o jsonpath='{.spec.template.spec.containers[0].resources}'; echo
```
```bash
kubectl get deploy -n prod galaxy-prod-gitops-galaxy-backend -o jsonpath='{.spec.template.spec.containers[0].resources}'; echo
```

**Expect:** prod has higher CPU and memory numbers.

- [ ] Replica counts differ per environment
- [ ] Environment variables differ per environment
- [ ] Resource limits differ per environment

---

## 3. Rolling back a bad deployment (Helm)

**What is being checked:** a broken version can be undone.

This runs in a temporary throwaway namespace so it does not disturb the real
environments. Ask the submitter to run it — it takes about two minutes.

```bash
helm install demo helm/gitops-galaxy -f environments/dev/values.yaml -n helm-demo --create-namespace --set testJob.enabled=false --set externalSecrets.enabled=false --wait
```

Now deliberately deploy a version that does not exist:

```bash
helm upgrade demo helm/gitops-galaxy -f environments/dev/values.yaml -n helm-demo --set backend.image.tag=9.9.9-does-not-exist --set testJob.enabled=false --set externalSecrets.enabled=false
```
```bash
kubectl get pods -n helm-demo
```

**Expect:** a pod stuck in `ImagePullBackOff` or `ErrImagePull` — it cannot find
that version. Note the *old* pod is still running and serving; Kubernetes
refused to remove it for a broken replacement.

Roll back:

```bash
helm rollback demo -n helm-demo
```
```bash
kubectl get pods -n helm-demo
```

**Expect:** the broken pod is gone, healthy pods remain.

```bash
helm history demo -n helm-demo
```

**Expect:** a numbered history showing install, upgrade, and rollback.

Clean up:

```bash
helm uninstall demo -n helm-demo && kubectl delete namespace helm-demo
```

- [ ] Broken version failed to start
- [ ] Healthy version kept running throughout
- [ ] Rollback restored the working state

---

## 4. ArgoCD is installed and working

**What is being checked:** the deployment tool is running and usable through
both its web interface and command line.

```bash
kubectl get pods -n argocd
```

**Expect:** several pods all `Running` — application-controller, repo-server,
server, redis, and image-updater.

Open **http://localhost:8081/** and log in as `admin`.

**Expect:** four tiles, all green, labelled `database`, `galaxy-dev`,
`galaxy-staging`, `galaxy-prod`. Click one — you get a diagram showing the
application and everything it created.

Command line:

```bash
argocd app list
```

**Expect:** the same four applications listed. (If this says the token expired,
ask the submitter to log in again — it is a session timeout, not a fault.)

- [ ] ArgoCD pods Running
- [ ] Web interface loads and shows four green applications
- [ ] Command line lists the same applications

---

## 5. The Git connection

**What is being checked:** ArgoCD can read the repository, and the password to
do so is stored securely rather than written in a file.

```bash
argocd repo list
```

**Expect:** one repository with `STATUS` = `Successful`.

```bash
kubectl get secret gitea-repo-creds -n argocd --show-labels
```

**Expect:** a secret exists, labelled `argocd.argoproj.io/secret-type=repository`.

Confirm the token is not in the repository:

```bash
grep -rn "GIT_TOKEN=" --include="*.yaml" --include="*.sh" . | grep -v "GIT_TOKEN}" || echo "No tokens committed"
```

**Expect:** `No tokens committed`.

- [ ] Repository connection Successful
- [ ] Credentials stored in a Kubernetes secret
- [ ] No tokens in the repository

---

## 6. The cluster matches Git

**What is being checked:** what is running is exactly what the repository says
should be running.

```bash
argocd app diff galaxy-prod
```

**Expect: no output at all.** An empty result means there is no difference
between Git and the cluster. This is the desired outcome.

- [ ] No differences between Git and the running cluster

---

## 7. Permissions are restricted (RBAC)

**What is being checked:** each component can only do what it needs, not
everything.

```bash
kubectl get configmap argocd-rbac-cm -n argocd -o jsonpath='{.data.policy\.csv}'; echo
```

**Expect:** rules where the default is `role:readonly`, and a role called
`image-updater` that is allowed only `get` and `update` — not delete, not sync.

```bash
argocd account list
```

**Expect:** an account `image-updater` whose capability is `apiKey` only,
meaning it cannot log into the web interface.

```bash
kubectl get role jenkins-observer -n prod -o yaml | grep -A10 "rules:"
```

**Expect:** only `get`, `list`, `watch` — read-only verbs. Jenkins can look at
the production namespace but cannot change anything in it.

- [ ] Default permission is read-only
- [ ] The image-updater account has minimal permissions
- [ ] Jenkins has read-only access to the application namespaces

---

## 8. Automatic drift correction

**What is being checked:** if someone changes the cluster by hand, it is put
back automatically. This is the heart of the project.

**Delete something and watch it return.**

```bash
kubectl get svc -n dev
```

Note there are two services. Now delete one:

```bash
kubectl delete service galaxy-dev-gitops-galaxy-backend -n dev
```
```bash
kubectl get svc -n dev
```

**Expect:** only one service now — you really did delete it.

Wait, then look again:

```bash
sleep 45 && kubectl get svc -n dev
```

**Expect:** it is back, with an `AGE` of a few seconds. Nobody recreated it —
ArgoCD noticed the cluster no longer matched Git and fixed it.

**Change a number and watch it revert.**

```bash
kubectl scale deployment galaxy-dev-gitops-galaxy-backend -n dev --replicas=5
```
```bash
kubectl get pods -n dev -l app=backend
```

**Expect:** five pods.

```bash
sleep 60 && kubectl get pods -n dev -l app=backend
```

**Expect:** back to one.

**Now the interesting part — try the same in staging:**

```bash
kubectl scale deployment galaxy-staging-gitops-galaxy-backend -n staging --replicas=4
```
```bash
sleep 60 && kubectl get pods -n staging -l app=backend
```

**Expect:** it stays at four. This is **deliberate, not a failure.** Staging runs
an autoscaler that legitimately controls the number of copies, so the
configuration explicitly excludes that setting from being reverted. Otherwise
ArgoCD and the autoscaler would fight each other continuously. Ask the submitter
to explain this one — it is a good question.

Reset it:

```bash
kubectl scale deployment galaxy-staging-gitops-galaxy-backend -n staging --replicas=2
```

- [ ] A deleted service was recreated automatically
- [ ] A manual scale change in dev was reverted automatically
- [ ] Staging behaves differently, and the submitter can explain why

---

## 9. Safe deletion ordering

**What is being checked:** when something is removed from Git, it is removed
from the cluster — but only after new things have deployed successfully.

```bash
kubectl get application galaxy-staging -n argocd -o jsonpath='{.spec.syncPolicy.syncOptions}'; echo
```

**Expect** to see `PruneLast=true`, `ApplyOutOfSyncOnly=true` and
`RespectIgnoreDifferences=true` in the list.

To see a deletion happen, ask the submitter to remove the staging autoscaler
from Git:

```bash
kubectl get hpa -n staging
```

**Expect:** one autoscaler exists. The submitter then edits
`environments/staging/values.yaml` to set the autoscaler to `false`, commits and
pushes, and syncs. Then:

```bash
kubectl get hpa -n staging
```

**Expect:** it is gone — because Git stopped asking for it.

The submitter should then restore it the same way.

- [ ] The three sync options are configured
- [ ] Removing a resource from Git removed it from the cluster

---

## 10. Automatic image updates

**What is being checked:** when a new version of the application is published,
it is picked up automatically — but only patch versions, not larger jumps.

```bash
kubectl get pods -n argocd -l app.kubernetes.io/name=argocd-image-updater
```

**Expect:** one pod, `Running`.

```bash
kubectl logs -n argocd -l app.kubernetes.io/name=argocd-image-updater --tail=15
```

**Expect:** repeating lines showing it checking applications. This proves it is
actively working, not just installed.

### The version rules

Look at the configuration:

```bash
kubectl get application galaxy-dev -n argocd -o jsonpath='{.metadata.annotations.argocd-image-updater\.argoproj\.io/image-list}'; echo
```

**Expect** something ending in `:~1.0`. That symbol means "accept 1.0.anything,
but not 1.1 or 2.0".

Look at the evidence in the log:

```bash
kubectl logs -n argocd -l app.kubernetes.io/name=argocd-image-updater --tail=60 | grep -i "eligible for consideration"
```

**Expect** a line such as `found 2 from 5 tags eligible for consideration`.
Five versions exist in the registry; only two passed the rule. The rejected ones
are the larger version jumps.

### The proof in Git history

```bash
git log --oneline -20 | grep "automatic update"
```

**Expect:** commits authored automatically, not by a person. Look at one:

```bash
git log --format="%an%n%s" -1 $(git log --format=%H --grep="automatic update" -1)
```

**Expect** the author to be `argocd-image-updater`.

> A robot wrote to the repository, and the cluster then updated itself from that
> commit. That is the automation working end to end.

- [ ] Image Updater pod Running and actively checking
- [ ] Version rule limits updates to patch versions
- [ ] The log shows some versions were rejected
- [ ] Git contains commits made automatically

---

## 11. The build pipeline

**What is being checked:** a complete automated workflow from code change to
production.

Open **http://localhost:8082/** and click the `gitops-galaxy` job.

**Expect:** a list of previous builds. Green means success, red means failure.
Some red builds are intentional — see section 12.

Click a **successful** build, then **Console Output**. Look for these stages in
order:

| Stage | What it did |
|---|---|
| Build | Built two container images |
| Scan | Security-scanned them with Trivy |
| Push | Uploaded them to Docker Hub |
| Dev | Waited for dev to pick up the new version |
| Promote to staging | Made a commit to Git |
| Verify staging | Checked staging works |
| Promote to prod | Made another commit |
| Verify prod | Checked production works |

Notice in the Push stage that the password appears as `****` — credentials are
hidden in the logs.

To see a live run, ask the submitter to start a build with a new version number.
It takes about six minutes. While it runs, notice the **Dev** stage repeatedly
printing the current version — the pipeline is *waiting* for the automatic
update, not deploying it.

Afterwards:

```bash
git log --oneline -6
```

**Expect:** commits from `jenkins` promoting the version, and commits from
`argocd-image-updater`.

```bash
grep -n "tag:" environments/*/values.yaml
```

**Expect:** all three environments on the same new version.

- [ ] A successful build shows all stages green
- [ ] Passwords are masked in the log
- [ ] Git contains promotion commits made by the pipeline
- [ ] All three environments end up on the new version

---

## 12. Rollback when something fails

**What is being checked:** if a deployment fails, the change is undone
automatically and production is protected.

Note the current state:

```bash
grep -n "tag:" environments/staging/values.yaml environments/prod/values.yaml
```

Ask the submitter to run a build with **FORCE_FAILURE** ticked. This makes the
staging check fail on purpose.

Watch the pipeline: build, scan, push and dev succeed, staging is promoted, then
staging verification fails. Production is **skipped entirely**.

Afterwards:

```bash
git log --oneline -4
```

**Expect:** a commit starting with `Revert "ci: promote ...`. The pipeline undid
its own change.

```bash
grep -n "tag:" environments/staging/values.yaml environments/prod/values.yaml
```

**Expect:** both back on the previous version. Production never received the bad
one.

> The red build is the correct result here. The pipeline was supposed to fail,
> and what matters is what it did about it.

- [ ] The pipeline detected the failure and stopped
- [ ] A revert commit was created automatically
- [ ] Staging returned to the previous version
- [ ] Production was never given the failing version

---

## 13. External secret management (extra)

**What is being checked:** the database password is stored in a dedicated
secrets system rather than in the repository.

```bash
kubectl get pods -n vault
```
```bash
kubectl get pods -n external-secrets
```

**Expect:** pods Running in both.

Look at the stored secret:

```bash
kubectl exec -n vault vault-0 -- vault kv get secret/database
```

**Expect:** a `postgres-password` entry.

Confirm it is being delivered into the cluster:

```bash
kubectl get externalsecret -A
```

**Expect:** four rows, all `SecretSynced` and `True`. One per environment plus
the database itself.

Confirm the password is not in the repository:

```bash
grep -rn "galaxyDbPass123" --exclude-dir=.git . || echo "none found"
```

**Expect:** exactly one hit, in `vault/setup-vault.sh`. That is the default
value used to *seed* Vault when first setting up, and it can be overridden. No
configuration file, chart or application definition contains a password.

- [ ] Vault and the secrets operator are running
- [ ] The password is stored in Vault
- [ ] Four secrets are syncing successfully
- [ ] No passwords in the deployment configuration

---

## 14. Multiple environments (extra)

```bash
kubectl get ns dev staging prod
```
```bash
kubectl get resourcequota -A | grep gitops
```
```bash
kubectl get networkpolicy -n prod
```

**Expect:** three separate namespaces, each with a resource quota limiting how
much it can consume, and network policies restricting what can talk to what.

Open all three application URLs. They should all work, and each is a completely
separate copy.

- [ ] Three isolated namespaces
- [ ] Each has resource limits and network restrictions
- [ ] All three environments serve the application

---

## 15. Extra security work

```bash
grep -n -A4 "stage('Scan')" Jenkinsfile
```

Then open any recent build's **Scan** stage output.

**Expect:** a vulnerability report listing CVEs by severity.

> Note: the scan reports but does not block the build. The submitter should be
> able to explain why — the base images have known issues with no available
> fixes, so blocking would prevent every build.

```bash
kubectl get networkpolicy -A | grep gitops
```

**Expect:** several policies. These block traffic by default and allow only
specific paths.

- [ ] Security scanning runs on every build
- [ ] Network policies restrict traffic between components

---

## Things that look wrong but are not

Please read this before reporting a fault.

| What you might see | Why it is fine |
|---|---|
| A red Jenkins build | Some builds intentionally fail to demonstrate rollback |
| `argocd` says the token expired | The command-line session times out; logging in again fixes it |
| Staging does not revert a manual scale change | Deliberate — an autoscaler owns that setting there |
| The app is on port 8080, not the normal one | Port-forwarding, because Minikube-in-WSL2 is not directly reachable |
| `Completed` pods | One-off jobs that finished successfully |
| An application briefly shows `Progressing` | It is mid-update; wait a few seconds |
| The security scan finds vulnerabilities | Reported deliberately; the base images have unfixed CVEs |
| A password appears in `vault/setup-vault.sh` | A setup default for seeding Vault, not deployed configuration |
| Vault has no password protection | Running in development mode deliberately, documented in the README |

---

## Summary checklist

- [ ] Four applications Synced and Healthy
- [ ] Database deployed from a chart, with working storage
- [ ] Connection test job succeeds
- [ ] Data survives deleting the database pod
- [ ] Custom chart with proper structure
- [ ] Three environments configured differently from one template
- [ ] Helm rollback works
- [ ] ArgoCD web interface and command line both work
- [ ] Git connection successful, credentials stored securely
- [ ] Cluster matches Git exactly
- [ ] Permissions are restricted appropriately
- [ ] Deleted resources are recreated automatically
- [ ] Manual changes are reverted automatically
- [ ] Removing something from Git removes it from the cluster
- [ ] Image updates happen automatically for patch versions only
- [ ] Larger version jumps are correctly ignored
- [ ] The pipeline runs end to end through all three environments
- [ ] A failed deployment rolls back automatically and does not reach production
- [ ] Secrets are stored in Vault, not in the repository
- [ ] Three isolated environments with quotas and network policies
- [ ] Security scanning present
- [ ] Documentation includes overview, setup and usage