# Setup a new github repo with a deployable service

1. go to github.com
2. goto `LegoHunter`Repositories https://github.com/orgs/LegoHunter/repositories
3. Click `New Repository`
4. Add .gitignore for Java
5. Add README
6. Click `Create Repository`
7. **_Ensure repository is Public, or github actions vars and secrets will not work_**
7. Click Create Repository 
7. Create `main` branch by clicking `develop` branch dropdown and select `Create main from develop`
8. Click Repository `Settings` on main toolbar
9. Edit the Default branch to be develop 
10. Back on Windows machine, cd to `d:/dev/projects/lego-collection`
11. clone new repository: `git clone <repo-url>`
12. Create sandbox springboot project: https://start.spring.io
13. Select `Maven` and latest Spring Boot release version
14. Group: `net.legohunter`
15. Artifact `<service-name>`
16. Update `Description`
17. Update `Package name`
18. Java `21` (LCMS standard LTS; see [Service standard](#service-standard-homelab-26))
19. Add Dependencies: `Lombok`, `Spring Configuration Processor`, `Spring Web`, `Spring Security`, `MyBatis Framework`, `MySQL Driver`, `Spring Boot Actuator`, `Distributed Tracing`, `Zipkin`, `Resilience4J`
20. Shortcut : https://start.spring.io/#!type=maven-project&language=java&platformVersion=3.5.10&packaging=jar&configurationFileFormat=properties&jvmVersion=21&groupId=io.legohunter&artifactId=external-service-catalog-processor&name=External%20Service%20Catalog%20Processor&description=Processes%20External%20Service%20Catalogs&packageName=io.legohunter.job&dependencies=lombok,configuration-processor,security,mybatis,mysql,actuator,distributed-tracing,cloud-resilience4j,prometheus,otlp-metrics
21. Click `Generate`
22. Expand downloaded zip file into cloned directory from previous step.
23. In IntelliJ, expand new module folder, and right-click `pom.xml` and select `Import As Maven Project`
24. Edit `<name>` in `pom.xml` as needed
25. Add `aspectj` and `mockito` test libraries to `pom.xml`
   ```
   		<dependency>
   			<groupId>org.assertj</groupId>
   			<artifactId>assertj-core</artifactId>
   			<scope>test</scope>
   		</dependency>
   		<dependency>
   			<groupId>org.mockito</groupId>
   			<artifactId>mockito-core</artifactId>
   			<scope>test</scope>
   		</dependency>
   ```
25. Add `<github.organization>LegoHunter</github.organization>` to pom.xml properties 
26. Add `<distributionManagement>` and `<repositories>` to pom.xml
```
    <distributionManagement>
        <repository>
            <id>github</id>
            <name>GitHub Packages</name>
            <url>https://maven.pkg.github.com/${github.organization}/${project.artifactId}</url>
        </repository>
    </distributionManagement>

    <repositories>
        <repository>
            <id>central</id>
            <url>https://repo1.maven.org/maven2</url>
        </repository>
        <repository>
            <id>github</id>
            <url>https://maven.pkg.github.com/${github.organization}/*</url>
            <snapshots>
                <enabled>true</enabled>
            </snapshots>
        </repository>
    </repositories>
```
26. Ensure project builds with `mvn clean install`

May have to change `@SpringBootApplication` to:

```java
@SpringBootApplication(exclude = {
        DataSourceAutoConfiguration.class
})
```

27. Ensure application runs locally in IntelliJ
28. Hit application in browser: `http://localhost:8080/actuator/health`
29. Commit and push a new feature branch named `feature/<JIRA>-<slug>`.
30. Create the Quay repository: log in to `quay.io`, create a **public** repository named after the
    service, and give the `tvattima+github` robot user **Write** permission.
31. Add the Kubernetes manifests and the CI caller described in [Service standard](#service-standard-homelab-26).
32. Push the feature branch. The push builds, tests and deploys the branch to `services-sandbox`;
    check the run, then `https://<service>.sandbox.internal.legohunter.io/actuator/health`.
33. The deploy runners already have rights in every `services-<env>` namespace: the shared
    `arc-deployer` in `services-sandbox` and `services-dev`
    ([../github-runner/rbac/arc-deployer.yaml](../github-runner/rbac/arc-deployer.yaml)) and the PROD-only
    `arc-deployer-prod` in `services-prod` ([../github-runner/rbac/arc-deployer-prod.yaml](../github-runner/rbac/arc-deployer-prod.yaml)).
    Never bind `arc-deployer` in `services-prod`. Each namespace also needs its `default-headers`
    Middleware (`kubernetes/configuration-files/default-headers-<env>.yaml`, applied once per namespace).
34. Set up the GitHub Environments and the PROD runner allowlist **before the first release**, as in
    [Release controls](#release-controls-homelab-29).

## Service standard (HOMELAB-26)

Every Kubernetes-deployed LCMS service follows this layout so the shared pipeline can build and
deploy it without per-service CI code. `lego-data-service` and `lego-data-ingress` are the
reference implementations.

### Environments

| Event | What runs | Target |
| --- | --- | --- |
| push to `feature/**` | tests, image `quay.io/tvattima/<service>:<pushed sha>` (expires after 26 weeks), deploy | `services-sandbox` (the live preview of the feature branch being worked on; the latest push wins) |
| PR `feature/*` -> `develop` | tests only, on the branch merged with the latest `develop` | - |
| PR merged into `develop` | tests on the merge commit, then the **only** image build for that commit: `quay.io/tvattima/<service>:dev-<merge sha>` (no expiry), deployed by digest - only if `DEPLOY_DEV_ENABLED` is `true` | `services-dev` |
| push to `release/**` (HOMELAB-180) | tests against the **release versions** of the libraries, the release gate (no `-SNAPSHOT` in any `pom.xml`, resolved dependency or library inside the jar), then the **only** image build for that commit: `quay.io/tvattima/<service>:rc-untested-<sha>` (no expiry), deployed by digest and smoke-checked. Only then *Release candidate ready* adds the tag `rc-<sha>`. The gate always runs; the image, the deploy and the `rc-<sha>` tag only if `DEPLOY_DEV_ENABLED` is `true` | `services-dev` |
| PR `release/*` -> `main` merged (the push of its merge commit to `main`) | **waits for the owner's approval** (the `prod` Environment), then **no rebuild** (build once, promote by digest): repeats the gate on the POMs of `main`, checks `main` has exactly the code of the merged release commit, adds the tag `prod-<main sha>` to that commit's `rc-<sha>` image and deploys the same digest from the PROD runner - only if `DEPLOY_PROD_ENABLED` is `true`. Fails if the commit has no `rc-<sha>` image. | `services-prod` |

Every deploy ends with a **smoke check** (E10): `https://<host from the IngressRoute>/actuator/health/readiness`
must return 200 with `"status":"UP"` within 2 minutes, which checks DNS, Traefik, TLS and the
`default-headers` Middleware end to end. If it does not, the run fails and GitHub sends its normal
failed-workflow notification to whoever pushed or merged (check your GitHub notification settings for
Actions). So every service must expose `/actuator/health/readiness` through its IngressRoute.

Every deploy pins the image by digest (`quay.io/tvattima/<service>@sha256:...`), so PROD runs
byte-for-byte the image DEV ran. Consequences: release to PROD only by merging a `release/*` branch
into `main` with a **merge commit** (never squash or rebase, never commit to `main` directly, never
merge `develop` into `main`: PROD refuses any `main` commit that is not a merge whose second parent
has a release candidate image), and keep the DEV gate open whenever the PROD gate is open. The
procedure is in [Service releases](#service-releases-homelab-180).

A feature push or PR that changes only documentation (`*.md`, `docs/**`, `LICENSE`) skips the
build, tests, image and deploy; merges into `develop`/`main` are never skipped. Each environment
deploys one run at a time per service. The services build with `mvn verify` (their Maven artifacts
are not published to GitHub Packages; only libraries publish).

### Repository layout

```
.github/workflows/build-test-deploy.yml   thin caller (below)
kubernetes/Containerfile
kubernetes/base/{deployment,service,ingress,kustomization}.yaml
kubernetes/overlays/{sandbox,dev,prod}/
src/main/resources/application.yml
src/main/resources/application-{sandbox,dev,prod,kubernetes}.yml
```

### CI caller

Copy this to `.github/workflows/build-test-deploy.yml` and change only `app`:

```yaml
name: Build Test Deploy

on:
  push:
    branches:
      - 'feature/**'
      # Release candidate: tests and release gate, image, DEV deploy (HOMELAB-180).
      - 'release/**'
      # PROD: the push of the release -> main merge commit (HOMELAB-29).
      - main
  pull_request:
    branches:
      - develop
    types:
      - opened
      - reopened
      - synchronize
      - closed

# Upper bound for the shared pipeline's jobs (each job narrows it further). contents:write is used
# only by prod-release, which tags each PROD release and creates its GitHub Release (HOMELAB-127).
permissions:
  contents: write
  packages: write

jobs:
  pipeline:
    uses: LegoHunter/lego-server-configuration/.github/workflows/k8s-service-pipeline.yml@develop
    with:
      app: <service>
      java-version: '21'
      quay-username: ${{ vars.QUAY_USERNAME }}
      deploy-dev-enabled: ${{ vars.DEPLOY_DEV_ENABLED == 'true' }}
      deploy-prod-enabled: ${{ vars.DEPLOY_PROD_ENABLED == 'true' }}
      jira-user-email: ${{ vars.JIRA_USER_EMAIL }}
    secrets:
      QUAY_TOKEN: ${{ secrets.QUAY_TOKEN }}
      JIRA_API_TOKEN: ${{ secrets.JIRA_API_TOKEN }}
```

The pipeline itself is [../.github/workflows/k8s-service-pipeline.yml](../.github/workflows/k8s-service-pipeline.yml).
`QUAY_USERNAME` (variable) and `QUAY_TOKEN` (secret) are shared by the existing services and are
not set per repository, so they are most likely LegoHunter organization settings.
`DEPLOY_DEV_ENABLED` / `DEPLOY_PROD_ENABLED` are unset (gates shut) until the target namespace,
its ExternalSecret, the deploy runner's RoleBinding, its `default-headers` Middleware
([../kubernetes/configuration-files/default-headers-<env>.yaml](../kubernetes/configuration-files/)) and
the environment's database exist, and, for PROD, the [release controls](#release-controls-homelab-29)
are in place. Keep them **repository** variables: the caller reads them in `with:`, where
Environment variables are not available.

### Release controls (HOMELAB-29)

PROD has two independent controls, and a new service needs both before its PROD gate opens.

**1. GitHub Environments: one approval per release.** In the repository's *Settings ->
Environments*, create:

| Environment | Protection |
| --- | --- |
| `sandbox` | none (deployment record only) |
| `dev` | none (deployment record only) |
| `prod` | **Required reviewers:** the owner (`tvattima`), with *Prevent self-review* **off** (there is a single maintainer). **Deployment branches and tags:** *Selected branches and tags*, one branch rule `main`. |

Or with `gh` (repository admin):

```bash
repo=LegoHunter/<service>
owner_id=$(gh api users/tvattima --jq .id)
gh api -X PUT repos/$repo/environments/sandbox
gh api -X PUT repos/$repo/environments/dev
gh api -X PUT repos/$repo/environments/prod --input - <<EOF
{"prevent_self_review": false,
 "reviewers": [{"type": "User", "id": $owner_id}],
 "deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
EOF
gh api -X POST repos/$repo/environments/prod/deployment-branch-policies -f name=main -f type=branch
```

Only the first PROD job, `prod-promote`, names `prod`, so a release pauses **once**, before anything
is tagged `prod-*` or deployed. Approve it in the run (*Review deployments*) to tag and deploy;
reject it and PROD and the image tags stay unchanged. `deploy-prod` deliberately names no
Environment (GitHub would ask again). `prod-promote` refuses to run if `prod` has no required reviewer
or no branch rule, because GitHub silently creates a missing Environment without protection. On the
GitHub Free plan, required reviewers exist only for **public** repositories, so a private service
repo cannot release to PROD.

The `prod` branch rule is checked against the run's ref. That is why PROD runs on the **push** to
`main` (`refs/heads/main`) and not on the merged pull request (`refs/pull/<n>/merge`).

**2. The PROD runner: no PROD rights anywhere else.** A runner's cluster rights come from its pod
ServiceAccount, not from a GitHub secret, so Environment approvals cannot protect them. Only
`deploy-prod` runs on `[arc-runner-prod]`, the only runner bound in `services-prod`. That runner fails
every job that is not a push to `main` from a repository in its allowlist. Add the new service to
`PROD_RUNNER_ALLOWED_REPOS` in
[../github-runner/helm/arc-runner-prod-values.yaml](../github-runner/helm/arc-runner-prod-values.yaml)
and run its `helm upgrade` ([../github-runner/README.md](../github-runner/README.md)). The shared
`[arc-runner]` (SANDBOX, DEV) has no rights in `services-prod`.

To trial a pipeline change, point one service's feature branch at the pipeline's feature branch
(`...k8s-service-pipeline.yml@feature/<branch>`), and switch back to `@develop` before merging.

### Service releases (HOMELAB-180)

The owner's rule: **a PROD deployment is built only on release versions of the LCMS libraries, never
on a SNAPSHOT.** `develop` and DEV may use SNAPSHOTs. So a service is not released by merging
`develop` into `main`; it is released from a branch on which every version is a release version:

| Step | Who | What happens |
| --- | --- | --- |
| 1. Release ticket | by hand | One Jira ticket per release, or per release train when related libraries and services go to PROD together. Assignee Claude, reporter the owner. Its key names the branches, commits and pull requests. |
| 2. Libraries first | [Library releases](#library-releases-homelab-180) | Every library the service names as `X.Y.Z-SNAPSHOT` must have its release `X.Y.Z` published. |
| 3. Prepare | `release-prepare.sh <key>` | Cuts `release/<key>` from `develop`. One commit turns every `X.Y.Z-SNAPSHOT` in the POMs into `X.Y.Z`, the service's own version included. No commit if the POMs hold no SNAPSHOT. |
| 4. Release candidate | push to `release/**` | Tests against the release libraries; the release gate; the image `rc-untested-<sha>`; deploy to DEV and smoke check; then *Release candidate ready* tags the image `rc-<sha>`. |
| 5. Pull request into `main` | by hand | Titled `<key>: Release <service>`. Wait for *Release candidate ready*. Merge with **Create a merge commit**, not squash or rebase. |
| 6. PROD | push to `main` | Pauses for the approval of the `prod` Environment. Then the gate on `main`'s POMs, the promotion of the `rc-<sha>` image, the deploy, the smoke check and the Release page with its *Libraries* section. |
| 7. Back-merge | `release-backmerge.sh <key>` | Branch `backmerge/<key>`: `main` merged back into `develop`. Pull request into `develop`, merged with a merge commit. |

Rules:

- **The gate** ([../.github/scripts/snapshot-gate.sh](../.github/scripts/snapshot-gate.sh)) fails on
  any `-SNAPSHOT`: in a `pom.xml` (even in a comment), in a resolved dependency, direct or
  transitive, and in the jar's `BOOT-INF/lib`. It names each one. To fix a refused release: release
  the library it names ([Library releases](#library-releases-homelab-180)), then cut the release
  branch again.
- **Only `rc-<sha>` reaches PROD.** That tag exists only for a release commit that passed the gate
  and whose image ran in DEV. A `develop` -> `main` merge has none and is refused, as is a release
  branch pushed while the DEV gate was shut.
- **What `develop` holds after a release** (owner, 2026-12-08): the release versions, not SNAPSHOTs.
  A service names a library SNAPSHOT only while it needs code of that library that is not released
  yet, and such a SNAPSHOT means: release that library before the service. Where `develop` moved a
  version after the release branch was cut, the back-merge keeps `develop`'s line.
- **The back-merge is not optional.** Without it the next release branch conflicts with `main` in
  `pom.xml`.
- **The back-merge builds and deploys nothing.** The pull request and DEV jobs only run for
  `feature/*` branches, so a `backmerge/*` pull request shows no checks and its merge starts no
  run. DEV keeps the release image, which has the same code; the next feature merge builds on the
  release versions.
- **No hotfix branch.** A fix goes through SANDBOX, DEV and PROD like any other change, so a release
  branch is always cut from `develop`.
- **DEV after a release branch push** runs the release build until the next feature merge into
  `develop`.

Run the scripts from the root of a clean clone of the service, for example
`bash ../lego-server-configuration/.github/scripts/release-prepare.sh HOMELAB-190`. They tell a
service from a library by `kubernetes/Containerfile`.

**One-time setup of a service:** add `'release/**'` to the push branches of
`build-test-deploy.yml` (see [CI caller](#ci-caller)). Optional and for the repository admin: a
branch protection rule on `main` that requires the check *pipeline / Release candidate ready*, so
the merge button stays off until the release candidate ran in DEV.

### Releases (HOMELAB-127)

Every successful PROD deploy ends with `prod-release`, which tags the `release/*` -> `main` merge
commit and creates a **GitHub Release** for it (the repository's *Releases* page). Nothing is
committed to any branch: `prod-promote` refuses a `main` whose code differs from the release branch,
so a `CHANGELOG.md` written to `main` would block the next release.

- **Tag:** `vYYYY.MM.DD` (America/New_York date of the release), then `vYYYY.MM.DD.2`, `.3` for
  more releases the same day. Title: `<service> <tag>`.
- **Notes**, in this order:
  1. *Tickets in this release*: every `HOMELAB-<n>` in the **subjects** of the commits since the
     previous release tag, grouped by Jira work type, with summary and status. Commit bodies are
     ignored, because they may name keys only as examples. Keys anywhere in the subject count, so
     older subjects ending in `(HOMELAB-<n>)` are found too.
  2. *Image*: `quay.io/tvattima/<service>:prod-<sha>`, its digest and the released commit.
  3. *Libraries* (HOMELAB-180): the LCMS libraries inside the image with their versions, read from
     the image's `io.legohunter.lcms.libraries` label. The `library-groups` input of the pipeline
     names the Maven group ids that count as LCMS libraries.
  4. GitHub's generated list of the pull requests merged since the previous release.
- **Re-runs:** if the merge commit already has its tag and Release, the job does nothing.
- **Jira never blocks a release:** with no token, a refused token or Jira unreachable, the Release
  is created with the keys only and the run shows a warning.
- **By hand:** [../.github/scripts/prod-release.sh](../.github/scripts/prod-release.sh) runs from a
  full clone of the service (`REPO`, `APP`, `MAIN_SHA`, optional Jira variables); `DRY_RUN=true`
  prints the tag and notes without creating anything.

The service repositories are **public**, so Release pages, including the Jira summaries, are public.

**Jira credentials** (organization level, shared by every service):

| Name | Kind | Value |
| --- | --- | --- |
| `JIRA_USER_EMAIL` | Actions **variable** | the Atlassian account the token belongs to (Claude's Jira user) |
| `JIRA_API_TOKEN` | Actions **secret** | an Atlassian API token **with scopes**, read-only: `read:jira-work` |

A scoped token is called through `https://api.atlassian.com/ex/jira/<cloudId>/...`; the script
looks the cloud id up from the site. Without these two, Releases are still created.

**Autolinks:** each service repository links `HOMELAB-<n>` everywhere on GitHub (Release notes,
commits, pull requests) to the Jira ticket. Repository admin, once per repository:

```bash
gh api -X POST repos/LegoHunter/<service>/autolinks -f key_prefix=HOMELAB- \
  -f url_template='https://vattima.atlassian.net/browse/HOMELAB-<num>' -F is_alphanumeric=false
```

### Containerfile

```dockerfile
FROM eclipse-temurin:21-jre-alpine
ARG JAR_FILE=target/*.jar
COPY ${JAR_FILE} app.jar
ENV HOME=/tmp
USER 10001:10001
ENTRYPOINT ["java","-jar","/app.jar"]
```

* Java 21 LTS, JRE only (no compiler or JDK tools), in step with `<java.version>21</java.version>` in `pom.xml` and the caller's `java-version`.
* Numeric non-root `USER 10001:10001`, so Kubernetes can verify `runAsNonRoot`. No `RUN` steps: the arm64 image is
  built on amd64 runners without emulation. The UID has no `/etc/passwd` entry, hence `HOME=/tmp`.
* No `-Dspring.profiles.active`: Spring reads `SPRING_PROFILES_ACTIVE` from the environment.
* No `quay.expires-after` label: the pipeline adds it to sandbox images only, so DEV/PROD images never expire.

### Runtime hardening (base `deployment.yaml`)

```yaml
    spec:
      securityContext:
        runAsNonRoot: true
        runAsUser: 10001
        runAsGroup: 10001
        fsGroup: 10001
        seccompProfile:
          type: RuntimeDefault
      terminationGracePeriodSeconds: 45
      containers:
        - name: <service>
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: ["ALL"]
          lifecycle:
            preStop:
              sleep:
                seconds: 10
          volumeMounts:
            - name: services-sandbox-external-secret   # keep first: overlays patch index 0
              mountPath: /etc/.credentials
              readOnly: true
            - name: tmp
              mountPath: /tmp
      volumes:
        - name: services-sandbox-external-secret
          secret:
            secretName: services-sandbox-external-secret
        - name: tmp
          emptyDir:
            sizeLimit: 512Mi
```

**Drain before shutdown:** the `preStop` sleep keeps a terminating pod serving for 10s while Traefik
drops it from its endpoints; only then does Spring Boot start its graceful shutdown (readiness
`OUT_OF_SERVICE`, up to 30s), and `terminationGracePeriodSeconds: 45` leaves room for both. Without it
every deploy returned 502/503 to callers for ~2s (measured: 5 failures vs 0 across a deploy).

`/tmp` is the only writable path. Spring Boot needs it (Tomcat work and multipart files), and so does
anything using `ImageIO` with streams: it caches to `imageio*.tmp` files in `java.io.tmpdir` and fails
with "Can't create cache file!" if that is not writable. Write any other scratch files under `/tmp`.

### Kubernetes overlays

The pipeline renders `kubernetes/overlays/<env>` with the image pinned by digest, applies it to
`services-<env>` and waits for the rollout.

The base (`kubernetes/base`) names **no environment** (HOMELAB-26 E6): no instance label on the pod,
a credentials volume `external-secret` with `secretName: set-by-overlay`, and an IngressRoute host
`<service>.set-by-overlay.invalid` with TLS `set-by-overlay`. An overlay that forgets a value
therefore fails safe instead of running against, or claiming the routes of, another environment.
Every overlay, sandbox included, sets:

* `namespace: services-<env>` and `labels: [{pairs: {app.kubernetes.io/instance: <env>}, includeTemplates: true}]`
  (so the pod gets the label too);
* `SPRING_PROFILES_ACTIVE=<env>,kubernetes` (`deployment-env-patch.yaml`);
* `deployment-<env>-patch.yaml`: `volumes/0/secret/secretName` = `services-<env>-external-secret`
  (mounted at `/etc/.credentials`);
* `ingress-patch.yaml`: host `<service>.<env>.internal.legohunter.io` and TLS secret `<env>-internal-legohunter-io-tls`.

Overlays list only `../../base` as resources. Objects shared by every service in a namespace, such as
the `default-headers` Middleware the IngressRoutes use, are created once per namespace from
[../kubernetes/configuration-files](../kubernetes/configuration-files/) (`default-headers-<env>.yaml`), not by a service.

### Spring profiles

* `application-<env>.yml` per environment: its own `spring.config.import` of the mounted
  credential files, `spring.datasource.database-key-name: rasppi5-01-lego-<env>`, and any
  environment-specific topics, buckets and endpoints. Never point a non-PROD profile at PROD data,
  or the PROD profile at `rasppi5-01-lego-prod-legacy`.
* `application-kubernetes.yml`: only in-cluster settings shared by every environment
  (`import-path: /etc/.credentials`, actuator/probes, OTEL endpoints).
* Only `application-prod.yml` sets `lego.environment.production: true`.

### Tests

Copy the consistency tests from `lego-data-service` (`src/test/java/.../config/`):
`KubernetesOverlayTest` (the base names no environment; every overlay targets its own namespace,
instance, profile, secret, host and TLS, and creates no namespace-shared objects), `SpringProfileEnvironmentTest` (every profile uses its own database key and imports) and
`RuntimeHardeningTest` (the Containerfile, the securityContext / `/tmp` rules and the drain settings above).

## Library standard (HOMELAB-26)

Every LCMS Maven library (published to GitHub Packages, consumed by services or other libraries)
calls the shared library pipeline instead of carrying its own CI code. Libraries have no
environments: they publish a `-SNAPSHOT` of the version in their `pom.xml`.

| Event | What runs |
| --- | --- |
| push to `feature/**` | `mvn deploy`: tests, then publish the SNAPSHOT (so another repo can pick up a feature-branch change without a PR) |
| PR -> `develop` | `mvn verify` only, on the branch merged with the latest `develop`; nothing is published |
| push to `develop` (a merge) | `mvn deploy` from `develop`, so the published SNAPSHOT returns to the merged code |

The latest push to any of those branches wins the SNAPSHOT. This pipeline publishes nothing from
`main`/`master`; release versions come from the release pipeline, see
[Library releases](#library-releases-homelab-180).
Docs-only pushes and PRs (`*.md`, `docs/**`, `LICENSE`) skip tests and publishing, and publishes
run one at a time per branch.

Copy this to `.github/workflows/build-test-deploy.yml`:

```yaml
name: Build Test Deploy

on:
  push:
    branches:
      - 'feature/**'
      - develop
  pull_request:
    branches:
      - develop
    types:
      - opened
      - reopened
      - synchronize

permissions:
  contents: read
  packages: write

jobs:
  pipeline:
    uses: LegoHunter/lego-server-configuration/.github/workflows/maven-library-pipeline.yml@develop
    with:
      java-version: '21'
```

* Java 21 LTS, in step with `<java.version>21</java.version>` and `<release>${java.version}</release>`
  in `pom.xml`. A different `java-version` is an exception and must name its ticket in a comment
  (today: `bricklink-html`, `bricklink-inventory`, `bricklink-fulfillment` stay on 22 until
  HOMELAB-27 moves them and `lego-command` onto the current libraries).
* `pom.xml` needs `distributionManagement` for `https://maven.pkg.github.com/LegoHunter/<repo>`
  with server id `github` (the id `setup-java` writes into `settings.xml`).
* `.gitignore` excludes `target/`.

The pipeline itself is [../.github/workflows/maven-library-pipeline.yml](../.github/workflows/maven-library-pipeline.yml).
Trial a change the same way as the service pipeline: point one library's feature branch at
`...maven-library-pipeline.yml@feature/<branch>` and switch back to `@develop` before merging.

### Library releases (HOMELAB-180)

A PROD deployment is built only on **release versions** of the LCMS libraries, never on a SNAPSHOT.
`develop` and DEV may use SNAPSHOTs. So the libraries that services ship to PROD also publish
release versions: lego-data, lego-imaging, bricklink-rest, bricklink-ajax and shipstation-rest.
The other libraries publish SNAPSHOTs only and need none of this.

A release is cut on a branch, published from `main` after an approval, and then merged back:

| Step | Who | What happens |
| --- | --- | --- |
| 1. Release ticket | by hand | One Jira ticket per release, or per release train when related libraries and services go to PROD together. Assignee Claude, reporter the owner. Its key names the branches, commits and pull requests. |
| 2. Prepare | `release-prepare.sh <key>` | Cuts `release/<key>-<version>` from `develop`. One commit turns every `X.Y.Z-SNAPSHOT` in the POMs into `X.Y.Z`: the library's own version (all modules) and its LCMS dependencies. |
| 3. Release check | push to `release/**` | The tests, then the release gate: no `-SNAPSHOT` in any `pom.xml` or resolved dependency. Refuses a version that already has its tag. Publishes nothing. |
| 4. Pull request into `main` | by hand | Titled `<key>: Release <library> <version>`. Merge with **Create a merge commit**, not squash or rebase. |
| 5. Publish | push to `main` | Pauses for the approval of the `release` Environment. Then repeats the gate and publishes the version to GitHub Packages. |
| 6. Release notes | after the publish | Tags the `main` commit `v<version>` and creates the GitHub Release: the Jira tickets from the commit subjects since the previous tag, the Maven coordinates of every module, GitHub's list of pull requests. |
| 7. Back-merge | `release-backmerge.sh <key>` | Branch `backmerge/<key>-<version>`: `main` merged back into `develop`, then the library's own version moves to the next SNAPSHOT (`1.1.0` -> `1.1.1-SNAPSHOT`, or `--next`). Its LCMS dependencies stay on the release versions. Pull request into `develop`, merged with a merge commit; its merge publishes the new SNAPSHOT. |
| 8. Consumers | by hand | Every consumer still on `X.Y.Z-SNAPSHOT` now builds against a SNAPSHOT nobody publishes any more. Move their `develop` to the **release version** `X.Y.Z` (owner, 2026-12-08). A consumer moves to the new SNAPSHOT only when it needs library code that is not released yet. |

Rules:

- **Versions** are semantic (`1.1.0`); the tag is `v1.1.0`.
- **A release version is published once.** GitHub Packages refuses a second publish of the same
  version. If a publish stops half-way (some modules uploaded), delete those package versions in
  GitHub before re-running the job.
- **Order:** release a library before the libraries and services that depend on it (lego-data before
  lego-imaging).
- **The back-merge is not optional.** Without it the next release branch conflicts with `main` in
  every `pom.xml`.
- **A branch on `feature/**` or `develop` with a non-SNAPSHOT version is refused** by the SNAPSHOT
  pipeline, so a release version cannot be published or overwritten from there.

The scripts are in [../.github/scripts](../.github/scripts): `release-prepare.sh`,
`release-backmerge.sh` and the gate, `snapshot-gate.sh`. Run them from the root of a clean clone of
the library, for example
`bash ../lego-server-configuration/.github/scripts/release-prepare.sh HOMELAB-190`. They are run by
hand, not by a workflow: a branch pushed with a workflow's own token does not start other workflows,
so the release check would not run.

**One-time setup of a library** (repository admin):

```bash
repo=LegoHunter/<library>
# 1. A main branch, if the library has none: start it at the current develop.
gh api -X POST repos/$repo/git/refs -f ref=refs/heads/main \
  -f sha=$(gh api repos/$repo/git/ref/heads/develop --jq .object.sha)
# 2. The release Environment: the owner approves each release, from main only.
owner_id=$(gh api users/tvattima --jq .id)
gh api -X PUT repos/$repo/environments/release --input - <<EOF
{"prevent_self_review": false,
 "reviewers": [{"type": "User", "id": $owner_id}],
 "deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
EOF
gh api -X POST repos/$repo/environments/release/deployment-branch-policies -f name=main -f type=branch
```

The release job refuses to run if `release` has no required reviewer or no branch rule. The Jira
settings (`JIRA_USER_EMAIL` variable, `JIRA_API_TOKEN` secret) and the `HOMELAB-` autolink are the
same as for services; see [Releases](#releases-homelab-127).

Then add `.github/workflows/release.yml`, next to `build-test-deploy.yml`:

```yaml
name: Release

on:
  push:
    branches:
      - 'release/**'
      - main

# Upper bound for the shared pipeline's jobs (each job narrows it further). contents:write is used
# only by the job that tags the release and creates its GitHub Release.
permissions:
  contents: write
  packages: write

jobs:
  release:
    uses: LegoHunter/lego-server-configuration/.github/workflows/maven-library-release.yml@develop
    with:
      java-version: '21'
      jira-user-email: ${{ vars.JIRA_USER_EMAIL }}
    secrets:
      JIRA_API_TOKEN: ${{ secrets.JIRA_API_TOKEN }}
```

The pipeline itself is [../.github/workflows/maven-library-release.yml](../.github/workflows/maven-library-release.yml).
