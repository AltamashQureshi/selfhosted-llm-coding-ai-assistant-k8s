<div align="center">

# Kimi Code + Ollama on Kubernetes

**A self-hosted AI coding assistant powered by a local LLM: three independent pods, one secure browser UI, no GPU required.**

![Kubernetes](https://img.shields.io/badge/Kubernetes-326CE5?style=flat-square&logo=kubernetes&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-2496ED?style=flat-square&logo=docker&logoColor=white)
![Ollama](https://img.shields.io/badge/Ollama-000000?style=flat-square&logo=ollama&logoColor=white)
![Kimi Code](https://img.shields.io/badge/Kimi_Code-1F6FEB?style=flat-square)
![NGINX](https://img.shields.io/badge/NGINX-009639?style=flat-square&logo=nginx&logoColor=white)
![Bash](https://img.shields.io/badge/Bash-4EAA25?style=flat-square&logo=gnubash&logoColor=white)
![Python](https://img.shields.io/badge/Python-3776AB?style=flat-square&logo=python&logoColor=white)

[Quick start](#quick-start) &nbsp;·&nbsp;
[Architecture](#1-project-overview-and-architecture) &nbsp;·&nbsp;
[Screenshots](#preview) &nbsp;·&nbsp;
[Operations](#10-common-operational-commands) &nbsp;·&nbsp;
[Security](#11-security-considerations) &nbsp;·&nbsp;
[Troubleshooting](#12-troubleshooting-guide)

</div>

---

## Highlights

- **Separate pods, separate lifecycles.** The model server (Ollama), the agent (Kimi Code) and the UI (nginx) are
  deployed, restarted and upgraded independently, each with persistent storage where it matters.
- **Manage LLMs from the browser.** Pull models with live progress, delete them, and switch the model Kimi uses,
  without `kubectl`.
- **Browser terminal and chat.** Kimi Code runs in a web terminal; a streaming chat tab talks to any installed model.
- **Single authenticated entry point.** Everything goes through an nginx proxy with a generated, hashed password;
  `ollama` and `kimi` are never exposed directly.
- **Built for small clusters.** A slim CPU-only Ollama image (no multi-GB GPU libraries), no CPU requests, containerd
  image import, and disk/StorageClass pre-flight warnings.
- **One script to operate it.** `deploy.sh build | deploy | status | logs | port-forward | delete`.

> [!NOTE]
> Deployed and exercised (Kimi terminal, model list, chat, probes and logs) on a single-node kubeadm cluster
> (Killercoda playground: ~19 GB disk, containerd, Cilium CNI, `local-path` StorageClass) with the default
> `qwen2.5:1.5b` model. Everything runs on CPU.

## Preview

<table>
  <tr>
    <td width="33%" align="center">
      <a href="docs/screenshots/04-web-ui-kimi-terminal.png"><img src="docs/screenshots/04-web-ui-kimi-terminal.png" alt="Kimi Code in the browser terminal"></a>
      <br><sub><b>Kimi Code terminal</b><br>running on the local model</sub>
    </td>
    <td width="33%" align="center">
      <a href="docs/screenshots/05-web-ui-models.png"><img src="docs/screenshots/05-web-ui-models.png" alt="Model manager"></a>
      <br><sub><b>Model manager</b><br>pull, delete, switch</sub>
    </td>
    <td width="33%" align="center">
      <a href="docs/screenshots/07-web-ui-chat.png"><img src="docs/screenshots/07-web-ui-chat.png" alt="Streaming chat"></a>
      <br><sub><b>Streaming chat</b><br>with any installed model</sub>
    </td>
  </tr>
</table>

The validation run (`kubectl` output, logs) is shown in sections [7](#7-validation-and-health-checks),
[9](#9-logging-and-monitoring) and the [screenshot index](#15-appendix-screenshot-index).

## Quick start

**Requires:** a Kubernetes cluster with a default StorageClass, `docker`, `kubectl`, `openssl`, and at least 5 GB of free
disk on the node (details in [section 3](#3-prerequisites-and-system-requirements)).

```bash
git clone https://github.com/AltamashQureshi/selfhosted-llm-coding-ai-assistant-k8s.git ~/kimi-k8s && cd ~/kimi-k8s

# 1. Pre-flight: the network must be healthy (this should take seconds, not minutes)
time docker run --rm --network=host ubuntu:24.04 apt-get update

# 2. Build both images and load them into the cluster
./deploy.sh build

# 3. Deploy everything (prints the generated web UI login once)
./deploy.sh deploy
```

Then open `http://<node-ip>:30080`, or run `./deploy.sh port-forward` and use `http://localhost:8080`.

> [!TIP]
> On Killercoda, open the top-right menu, choose **Traffic/Ports**, and use custom port `30080`.

---

## Table of contents

1. [Project overview and architecture](#1-project-overview-and-architecture)
2. [Repository structure](#2-repository-structure)
3. [Prerequisites and system requirements](#3-prerequisites-and-system-requirements)
4. [Environment setup](#4-environment-setup)
5. [Docker and Kubernetes deployment workflow](#5-docker-and-kubernetes-deployment-workflow)
6. [Configuration management](#6-configuration-management)
7. [Validation and health checks](#7-validation-and-health-checks)
8. [Using the web UI](#8-using-the-web-ui)
9. [Logging and monitoring](#9-logging-and-monitoring)
10. [Common operational commands](#10-common-operational-commands)
11. [Security considerations](#11-security-considerations)
12. [Troubleshooting guide](#12-troubleshooting-guide)
13. [Upgrade and maintenance procedures](#13-upgrade-and-maintenance-procedures)
14. [Known limitations](#14-known-limitations)
15. [Appendix: screenshot index](#15-appendix-screenshot-index)
16. [Roadmap, contributing and license](#16-roadmap-contributing-and-license)

---

## 1. Project overview and architecture

### Components

| Pod / Deployment | Image                              | Responsibility                                                                                         | Persistent storage            |
|------------------|------------------------------------|--------------------------------------------------------------------------------------------------------|-------------------------------|
| `ollama`         | `ollama-cpu` (built from this repo)| Serves the LLMs (Ollama API on `11434`). Pulls the default model in the background on first start.       | `ollama-models` PVC, 10 Gi    |
| `kimi`           | `kimi-code` (built from this repo) | Runs the Kimi Code CLI in a browser terminal ([ttyd](https://github.com/tsl0922/ttyd), `7681`) plus a small control API (`8081`) that switches the active model. | `kimi-workspace` PVC, 5 Gi    |
| `webui`          | `nginx:1.27-alpine` (stock)        | Single entry point: HTTP basic-auth login, static front end, and reverse proxy to the other two pods.  | none (config via ConfigMap)   |

### Request flow

```mermaid
flowchart LR
    U(["Browser"]) -->|"HTTP :30080 (NodePort)"| W
    subgraph NS["namespace: kimi-ai"]
        direction LR
        W["<b>webui</b><br/>nginx + basic auth"]
        K["<b>kimi</b><br/>ttyd + Kimi Code CLI<br/>control API :8081"]
        O["<b>ollama</b><br/>LLM server :11434"]
        W -->|"/terminal/"| K
        W -->|"/kimi-api/"| K
        W -->|"/ollama/"| O
        K -->|"OpenAI-compatible /v1"| O
    end
    O --- PV1[("ollama-models PVC 10Gi")]
    K --- PV2[("kimi-workspace PVC 5Gi")]
```

<details>
<summary>Detailed request routing (text version)</summary>

```
                          ┌───────────────────────────── namespace: kimi-ai ─────────────────────────────┐
                          │                                                                              │
Browser ──HTTP──► NodePort│ 30080 ─► webui (nginx :8080, basic auth)                                     │
                          │            ├─ /            static page: Kimi Terminal · Models · Chat        │
                          │            ├─ /terminal/   ──► kimi   :7681  ttyd ─► Kimi Code CLI           │
                          │            ├─ /kimi-api/   ──► kimi   :8081  GET /state, POST /model         │
                          │            ├─ /ollama/     ──► ollama :11434 pull · delete · chat · tags     │
                          │            └─ /healthz     (no auth; used by the readiness probe)            │
                          │                                                                              │
                          │ kimi ──► http://ollama:11434/v1   (OpenAI-compatible endpoint, in-cluster)   │
                          └──────────────────────────────────────────────────────────────────────────────┘
```

</details>

Only `webui` is exposed (NodePort `30080`). `ollama` and `kimi` are `ClusterIP` services and are reachable **only through
the authenticated proxy**.

### Design decisions

- **Three pods, three lifecycles.** The model server, the agent and the UI can be restarted, upgraded or scaled
  independently. Model files live on their own volume, so redeploying Kimi or the UI never re-downloads models.
- **Model switching without `kubectl`.** `kimi/ctl.py` regenerates Kimi's `config.toml` from the models that are
  actually installed in Ollama every time a terminal session starts, and stores the chosen model in
  `/workspace/.kimi-model` (on the PVC). The UI's *Use in Kimi* button calls `POST /kimi-api/model`.
- **Slim CPU-only Ollama image.** The official `ollama/ollama` image bundles CUDA/ROCm libraries and needs roughly 10 GB
  of free disk to pull and unpack, which is more than small lab nodes have. `images/ollama/Dockerfile` streams the
  official release archive and **skips every `*cuda*` / `*rocm*` file while extracting**, so those files are never
  written to disk. For GPU nodes, use the official image instead (see [Configuration](#6-configuration-management)).
- **Images are built locally and imported into containerd** (no registry needed for a single node). For multi-node or
  remote clusters, push to a registry instead.
- **Small, requests-light resource profile.** Pods declare memory requests and limits but **no CPU requests**, so they
  schedule on tiny single-node clusters where the control plane already reserves most CPU.

---

## 2. Repository structure

```
.
├── README.md                     this document
├── deploy.sh                     build / deploy / status / logs / port-forward / delete
├── .gitignore
├── docs/
│   └── screenshots/              evidence of a successful run (secrets redacted), see appendix
├── images/
│   ├── kimi/
│   │   ├── Dockerfile            ubuntu:24.04 + ttyd + python3 + Kimi Code (single stage, slow layers first)
│   │   ├── entrypoint.sh         syncs config, starts the control API (:8081) and ttyd (:7681, base path /terminal)
│   │   ├── ctl.py                config generator + control API (stdlib only): GET /state, POST /model
│   │   └── kimi-session          runs per browser terminal: sync config, then launch `kimi` (falls back to bash)
│   └── ollama/
│       └── Dockerfile            slim CPU-only Ollama (GPU libraries excluded while extracting)
├── k8s/
│   ├── 10-ollama.yaml            PVC + Deployment + Service (ClusterIP 11434)
│   ├── 20-kimi.yaml              PVC + Deployment + Service (ClusterIP 7681, 8081)
│   └── 30-webui.yaml             Deployment + Service (NodePort 30080 → 8080)
└── web/
    ├── index.html                front end: Kimi Terminal, Models manager, Chat
    └── nginx.conf                basic auth + reverse proxy; shipped to the cluster as ConfigMap `webui-files`
```

Resources created in the cluster (namespace `kimi-ai`):

| Kind           | Name                                   | Created from                  |
|----------------|----------------------------------------|-------------------------------|
| Namespace      | `kimi-ai`                              | `deploy.sh`                   |
| Secret         | `webui-auth` (htpasswd entry)          | `deploy.sh` (generated)       |
| ConfigMap      | `webui-files` (`index.html`, `default.conf`) | `deploy.sh` from `web/`  |
| PVC            | `ollama-models`, `kimi-workspace`      | `k8s/10-ollama.yaml`, `k8s/20-kimi.yaml` |
| Deployment     | `ollama`, `kimi`, `webui`              | `k8s/*.yaml`                  |
| Service        | `ollama`, `kimi` (ClusterIP), `webui` (NodePort) | `k8s/*.yaml`        |

---

## 3. Prerequisites and system requirements

### 3.1 Requirements

| Item            | Requirement                                                                                          |
|-----------------|------------------------------------------------------------------------------------------------------|
| Kubernetes      | Any conformant cluster with `kubectl` access and a **default StorageClass** (e.g. `local-path`)       |
| Container build | Docker (BuildKit) on the machine that runs `deploy.sh`                                               |
| Tools           | `kubectl`, `docker`, `openssl` (password hashing), `bash`; `ctr`, `ssh`, `scp` for containerd image import |
| Node CPU        | Any x86-64 / arm64 CPU. No GPU needed. Pods set no CPU requests, so they fit on small nodes          |
| Node memory     | ≥ 2 GiB free for the default `qwen2.5:1.5b` (Ollama limit 3 Gi). 7B-class models need 8 GiB or more |
| Node disk       | **≥ 5 GB free** on the filesystem used by containerd/Docker and `local-path` volumes (see note below) |
| Network         | Outbound HTTPS to: Docker Hub (base images), Ubuntu mirrors (apt), `code.kimi.com` (Kimi installer), `ollama.com` (Ollama release + models) |
| Browser         | Any modern browser (the terminal and chat use WebSockets and streaming fetch)                        |

> [!WARNING]
> **Disk sizing.** Observed on the validation cluster: the two built images added roughly 1.4 GB (7.2 GB free before the
> build, 5.8 GB free after import), and the default model is 986 MB. The kubelet starts **evicting pods and garbage-collecting
> images when free space falls to about 1 GB** (observed eviction threshold: 984 MB). Do not run this on a nearly full disk.
> Larger models need proportionally more space on the `ollama-models` volume (default 10 Gi).

### 3.2 Before running the script: network pre-flight check

The most common cause of very slow builds is **network trouble between Docker's bridge network and the Ubuntu mirrors**
(symptom: `apt-get update` stalls for ~30 s per file with repeated `Ign:` lines, and a build can take 15+ minutes).
Run this check first. It uses the **host network**, which is also how `deploy.sh build` builds the images:

```bash
cd ~/kimi-k8s
time docker run --rm --network=host ubuntu:24.04 apt-get update
```

Expected result: a stream of `Get:` lines and a final `real` time of **a few seconds to well under a minute**.
If it takes minutes, or shows repeated `Ign:` lines, fix the network (or set `APT_MIRROR`, see
[Troubleshooting](#12-troubleshooting-guide)) before building.

![Pre-flight: project generation and apt network test](docs/screenshots/01-preflight-apt-network-test.png)

*Screenshot 1: generating the project files, then the pre-flight `apt-get update` test with host networking (the first
run also pulls the `ubuntu:24.04` base image). The capture stops mid-output; wait for `real` to be printed.*

---

## 4. Environment setup

### 4.1 Get the code

```bash
git clone https://github.com/AltamashQureshi/selfhosted-llm-coding-ai-assistant-k8s.git ~/kimi-k8s
cd ~/kimi-k8s
chmod +x deploy.sh images/kimi/entrypoint.sh images/kimi/kimi-session   # only if your checkout lost the exec bits
```

### 4.2 Verify the cluster and tooling

```bash
kubectl cluster-info
kubectl get nodes -o wide
kubectl get sc                                   # one StorageClass must be marked "(default)"
docker version --format '{{.Server.Version}}'
command -v ctr openssl ssh scp                   # ctr/ssh/scp are needed for containerd image import
kubectl get nodes -o jsonpath='{.items[0].status.nodeInfo.containerRuntimeVersion}{"\n"}'   # e.g. containerd://2.x
df -h /                                          # confirm >= 5 GB free (see 3.1)
```

If no default StorageClass exists, install Rancher's `local-path` provisioner and mark it default
(`deploy.sh` prints these same commands if it detects the problem):

```bash
kubectl apply -f https://raw.githubusercontent.com/rancher/local-path-provisioner/v0.0.30/deploy/local-path-storage.yaml
kubectl patch sc local-path -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'
```

### 4.3 Free disk space if needed

```bash
docker system prune -af            # Docker's own images and build cache
crictl rmi --prune                 # images no pod is using (do not run during a pull)
df -h / | tail -1
```

> [!IMPORTANT]
> Under disk pressure the kubelet garbage-collects *unused* images, including your imported
> `kimi-code` image if no pod is currently using it. If a pod later shows `ImagePullBackOff` for a local image,
> re-run `./deploy.sh build`.

---

## 5. Docker and Kubernetes deployment workflow

```
 1. pre-flight        time docker run --rm --network=host ubuntu:24.04 apt-get update
 2. build images      docker build  images/kimi   → kimi-code:latest
                      docker build  images/ollama → ollama-cpu:latest      (both with --network=host)
 3. load images       docker save → ctr -n k8s.io images import   on every node (auto-detected containerd)
 4. deploy            namespace → secret(webui-auth) → ollama → kimi → ConfigMap(webui-files) → webui
 5. wait              rollout status for ollama, kimi, webui
 6. access            NodePort 30080  (or: ./deploy.sh port-forward → http://localhost:8080)
```

### Step 1. Build and load the images

```bash
cd ~/kimi-k8s
./deploy.sh build
```

What it does:

- Builds `kimi-code:latest` from `images/kimi` and `ollama-cpu:latest` from `images/ollama` using
  `DOCKER_BUILDKIT=1 docker build --progress=plain --network=host` (per-step timings are printed; **do not add
  `--no-cache`** unless you intend to re-download everything; use `NOCACHE=1` deliberately for upgrades).
- Detects a containerd-based cluster and imports both images into **every node** (`docker save` → `ctr -n k8s.io images
  import`, using `scp`/`ssh` for remote nodes), then clears Docker's build cache to save disk and prints free space.
- On other platforms: `LOAD=kind`, `LOAD=minikube`, or `LOAD=push` (see below).

Expected tail of the output (see screenshot 2 for the real capture):

```
docker.io/library/kimi-code:latest        saved
docker.io/library/ollama-cpu:latest       saved
Importing       elapsed: 19.3s  total:   0.0 B  (0.0 B/s)
/dev/vda1        19G   13G  5.8G  69% /
```

### Step 2. Deploy

```bash
./deploy.sh deploy
```

Expected output (the password is generated once and printed **only** on the first run; it is redacted in the screenshot):

```
namespace/kimi-ai created
secret/webui-auth created
>>> Web UI login:  admin / <generated-password>
persistentvolumeclaim/ollama-models created
deployment.apps/ollama created
service/ollama created
persistentvolumeclaim/kimi-workspace created
deployment.apps/kimi created
service/kimi created
configmap/webui-files created
deployment.apps/webui created
service/webui created
Waiting for deployment "ollama" rollout to finish: 0 of 1 updated replicas are available...
deployment "ollama" successfully rolled out
deployment "kimi" successfully rolled out
deployment "webui" successfully rolled out

Web UI:  http://<node-ip>:30080     (or: ./deploy.sh port-forward  ->  http://localhost:8080)
```

![Image import and deploy output](docs/screenshots/02-build-import-and-deploy.png)

*Screenshot 2: image import into containerd, then `./deploy.sh deploy` rolling out all three deployments. The generated
login password is redacted.*

`deploy` also runs two pre-flight warnings: free disk below ~10 GB **when using the official Ollama image**, and a
missing default StorageClass, plus a notice if the Kimi image is not present on the node.

### Step 3. Open the UI

| Environment                       | How                                                                                            |
|-----------------------------------|------------------------------------------------------------------------------------------------|
| Any cluster with reachable nodes  | `http://<node-ip>:30080`                                                                       |
| Anywhere with `kubectl`           | `./deploy.sh port-forward` then `http://localhost:8080` (listens on `0.0.0.0:8080`)            |
| Killercoda                        | Top-right menu → **Traffic/Ports** → custom port `30080` (or use port-forward and port `8080`) |

Log in as `admin` with the password printed by `deploy`. The default model downloads in the background on first start;
watch it with `./deploy.sh logs ollama`. The **Models** tab shows it as soon as the download finishes.

### Remote, multi-node and registry-based clusters

Images must be pullable by every node. Use unique tags and a registry you control:

```bash
export KIMI_IMAGE=registry.example.com/team/kimi-code:1.0
export OLLAMA_CPU_IMAGE=registry.example.com/team/ollama-cpu:1.0
LOAD=push ./deploy.sh build
./deploy.sh deploy
```

`LOAD=kind` and `LOAD=minikube` load the images into those local clusters. If your registry is private, add an
`imagePullSecret` to the Deployments.

### Using the official Ollama image (GPU or plenty of disk)

```bash
BUILD_OLLAMA=0 ./deploy.sh build                       # only build the Kimi image
OLLAMA_IMAGE=ollama/ollama:latest ./deploy.sh deploy   # needs ~10 GB free on first pull
```

For GPUs also add `nvidia.com/gpu: 1` under `limits` in `k8s/10-ollama.yaml` (requires the NVIDIA device plugin).

---

## 6. Configuration management

### 6.1 `deploy.sh` environment variables

| Variable           | Default                | Meaning                                                                                     |
|--------------------|------------------------|---------------------------------------------------------------------------------------------|
| `NS`               | `kimi-ai`              | Namespace                                                                                   |
| `KIMI_IMAGE`       | `kimi-code:latest`     | Kimi image name/tag                                                                         |
| `OLLAMA_CPU_IMAGE` | `ollama-cpu:latest`    | Slim Ollama image name/tag (what `build` produces)                                          |
| `OLLAMA_IMAGE`     | `$OLLAMA_CPU_IMAGE`    | Image the cluster runs for Ollama; set `ollama/ollama:latest` for the official image         |
| `BUILD_OLLAMA`     | `1`                    | `0` skips building the slim Ollama image                                                    |
| `LOAD`             | auto                   | `containerd` (auto-detected), `kind`, `minikube`, or `push`                                 |
| `NOCACHE`          | `0`                    | `1` = `docker build --no-cache` (use for upgrades, see section 13)                          |
| `BUILD_NETWORK`    | `host`                 | Docker build network; `default` disables host networking                                    |
| `APT_MIRROR`       | empty                  | Alternative Ubuntu mirror, e.g. `http://in.archive.ubuntu.com/ubuntu`                       |
| `WEBUI_USER`       | `admin`                | Web UI username                                                                             |
| `WEBUI_PASS`       | generated              | Web UI password. If set, the `webui-auth` secret is recreated with it                       |

### 6.2 Where each setting lives

| What                          | File / setting                                                  | Apply with                        |
|-------------------------------|-----------------------------------------------------------------|-----------------------------------|
| Default model (first pull)    | `DEFAULT_MODEL` env in `k8s/10-ollama.yaml` **and** `k8s/20-kimi.yaml` | `./deploy.sh deploy`       |
| Active model for Kimi         | Web UI → Models → *Use in Kimi* (stored in `/workspace/.kimi-model`) | click, then *Restart Kimi session* |
| Kimi context size             | `MAX_CONTEXT_SIZE` in `k8s/20-kimi.yaml` (default `65536`)      | `./deploy.sh deploy`              |
| Kimi command name             | `KIMI_CMD` in `k8s/20-kimi.yaml` (default `kimi`)               | `./deploy.sh deploy`              |
| Resources                     | `resources:` in each manifest (see table below)                 | `./deploy.sh deploy`              |
| Volume sizes                  | `storage:` in the PVCs of `10-ollama.yaml` / `20-kimi.yaml`     | set **before** first deploy; resizing needs a StorageClass that allows expansion |
| Front end / proxy             | `web/index.html`, `web/nginx.conf`                              | `./deploy.sh deploy` (updates the ConfigMap and restarts nginx) |
| NodePort                      | `nodePort: 30080` in `k8s/30-webui.yaml`                        | `./deploy.sh deploy`              |

Configured resources:

| Pod      | Requests          | Limits           | Notes                                                              |
|----------|-------------------|------------------|--------------------------------------------------------------------|
| `ollama` | memory `512Mi`    | memory `3Gi`     | No CPU request by design. Raise limits for 7B+ models (e.g. 12Gi). `OLLAMA_KEEP_ALIVE=30m` keeps a model loaded for 30 min |
| `kimi`   | memory `128Mi`    | memory `2Gi`     |                                                                    |
| `webui`  | memory `32Mi`     | memory `128Mi`   |                                                                    |

Probes: `ollama` readiness/liveness `GET /api/tags`; `kimi` TCP `7681`; `webui` readiness `GET /healthz`. Strategy is
`Recreate` for `ollama` and `kimi` (ReadWriteOnce volumes), default rolling update for `webui`.

### 6.3 How Kimi's config is generated

`ctl.py sync` runs at container start and at the start of every terminal session. It queries Ollama's `/api/tags` and
writes `/root/.kimi-code/config.toml`. With one installed model it looks like:

```toml
default_model = "qwen2.5:1.5b"

[providers.ollama]
type = "openai"
base_url = "http://ollama:11434/v1"
api_key = "ollama"

[models."qwen2.5:1.5b"]
provider = "ollama"
model = "qwen2.5:1.5b"
max_context_size = 65536
capabilities = ["tool_use"]
display_name = "qwen2.5:1.5b (Ollama)"
```

If the selected model is deleted, Kimi falls back to the first installed model. If Ollama is unreachable, the config is
still written with the selected model so the terminal starts.

### 6.4 Control API (internal, exposed via the proxy at `/kimi-api/`)

| Method | Path      | Body                         | Result                                                                      |
|--------|-----------|------------------------------|-----------------------------------------------------------------------------|
| GET    | `/state`  | none                         | `{"selected": "...", "installed": [...], "ollama_reachable": true}`         |
| POST   | `/model`  | `{"model": "qwen2.5:1.5b"}`  | Saves the choice and regenerates the config. `400` if the model is not installed or the name is invalid, `503` if Ollama is unreachable |

### 6.5 Image and release management

- Use **immutable, unique tags** for anything beyond a lab (`kimi-code:20261124`), not `latest`. Kubernetes only rolls
  out a change when the image reference in the Deployment changes.
- The images track the **latest** Kimi Code installer and Ollama release at build time. Record the versions you ran
  (`kubectl -n kimi-ai exec deploy/ollama -- ollama --version`; Kimi shows its version in the terminal banner).
- Both Deployments use `imagePullPolicy: IfNotPresent`, so locally built/imported images are used as-is.

---

## 7. Validation and health checks

### 7.1 Cluster state

```bash
kubectl -n kimi-ai get all -o wide
./deploy.sh status          # pods, services and PVCs
```

Expected: three pods `1/1 Running` with `0` restarts, services `kimi` and `ollama` as ClusterIP, `webui` as NodePort
`80:30080/TCP`, and all three Deployments `1/1`.

![kubectl get all](docs/screenshots/03-kubectl-get-all.png)

*Screenshot 3: `kubectl get all -n kimi-ai -o wide`. Note the images `kimi-code:latest`, `ollama-cpu:latest`,
`nginx:1.27-alpine`. The extra `webui` ReplicaSet with 0 replicas is the previous revision left by `rollout restart`.*

### 7.2 Health-check checklist

Run these through a port-forward (`./deploy.sh port-forward` in one terminal). Replace `PASS` with your password.

| # | Check                              | Command                                                                                              | Expected                                                |
|---|------------------------------------|------------------------------------------------------------------------------------------------------|---------------------------------------------------------|
| 1 | Pods Ready, no restarts            | `kubectl -n kimi-ai get pods`                                                                        | `1/1 Running`, `RESTARTS 0`                             |
| 2 | Proxy alive (no auth)              | `curl -s localhost:8080/healthz`                                                                     | `ok`                                                    |
| 3 | Auth enforced                      | `curl -s -o /dev/null -w '%{http_code}\n' localhost:8080/`                                           | `401`                                                   |
| 4 | Login works                        | `curl -s -o /dev/null -w '%{http_code}\n' -u admin:PASS localhost:8080/`                             | `200`                                                   |
| 5 | Ollama reachable, model present    | `curl -s -u admin:PASS localhost:8080/ollama/api/tags \| jq '.models[].name'`                        | `"qwen2.5:1.5b"`                                        |
| 6 | Kimi control API                   | `curl -s -u admin:PASS localhost:8080/kimi-api/state`                                                | `{"selected": "qwen2.5:1.5b", ..., "ollama_reachable": true}` |
| 7 | Model generates text               | `curl -s -u admin:PASS localhost:8080/ollama/api/generate -d '{"model":"qwen2.5:1.5b","prompt":"Say hi","stream":false}' \| jq -r .response` | A short greeting (first call may take seconds while the model loads) |
| 8 | In-cluster path Kimi → Ollama      | `kubectl -n kimi-ai exec deploy/kimi -- curl -s http://ollama:11434/api/tags`                        | JSON listing the models                                 |
| 9 | Generated Kimi config              | `kubectl -n kimi-ai exec deploy/kimi -- cat /root/.kimi-code/config.toml`                            | `default_model = ...` and a `[models."..."]` block per model |
| 10| Volumes bound                      | `kubectl -n kimi-ai get pvc`                                                                         | `ollama-models` and `kimi-workspace` `Bound`            |
| 11| Node healthy                       | `kubectl describe node \| grep -E "Taints\|DiskPressure"`                                            | `Taints: <none>`, `DiskPressure False`                  |
| 12| End to end                         | Open the UI → Kimi Terminal → send a prompt                                                          | Banner shows your model; the agent answers              |

> [!NOTE]
> A `PersistentVolumeClaim` with the `local-path` class can show `Pending` (event `WaitForPodScheduled`) until its
> pod is scheduled. That is normal; it binds as soon as the pod lands on a node.

---

## 8. Using the web UI

### Kimi Terminal

The Kimi Code CLI running inside the `kimi` pod, in your browser. The header shows the model currently configured, and
the status pills show Ollama and Kimi health. **Restart Kimi session** reloads the terminal (and re-reads the config);
**Open in new tab** pops the terminal out.

![Kimi terminal](docs/screenshots/04-web-ui-kimi-terminal.png)

*Screenshot 4: Kimi Code (v2.7.3 in this run) using `qwen2.5:1.5b (Ollama)`, working directory `/workspace`, context
`0/64k`. The "Kimi K3.1 Pro is ready" line is Kimi's own banner, unrelated to the local model.*

### Models

Lists every model installed in Ollama with size and modification time. From here you can:

- **Use in Kimi** - make a model the one Kimi uses (then click *Restart Kimi session* on the terminal tab).
- **Delete** - remove a model and free its disk space.
- **Pull** - download any model by name with a live progress bar.

![Models tab](docs/screenshots/05-web-ui-models.png)

*Screenshot 5: the default model (986 MB) marked "used by Kimi".*

![Pull suggestions](docs/screenshots/06-web-ui-model-pull-suggestions.png)

*Screenshot 6: the pull box suggests common models (`qwen2.5-coder:7b`, `llama3.2:3b`, `deepseek-r1:8b`, ...). Any name
from the Ollama library works if it fits your memory and disk. Kimi works best with models that support tool calling
(qwen2.5 / qwen2.5-coder, llama3.1+).*

### Chat

A plain streaming chat with any installed model (independent of Kimi), useful to sanity-check a model quickly.

![Chat tab](docs/screenshots/07-web-ui-chat.png)

*Screenshot 7: streaming chat against `qwen2.5:1.5b`.*

---

## 9. Logging and monitoring

### 9.1 What logs where

| Source          | How to read                                  | Content                                                                                         |
|-----------------|----------------------------------------------|-------------------------------------------------------------------------------------------------|
| `ollama` pod    | `./deploy.sh logs ollama`                    | Ollama (GIN) request log, model load/unload messages, and the default model's pull progress (started in a `postStart` hook, output goes to the pod log). Kubelet probes appear as `GET /api/tags` every ~10 s |
| `kimi` pod      | `./deploy.sh logs kimi`                      | ttyd/libwebsockets notices such as `[wsisrv\|61\|adopted]`, emitted as connections open and close (including the kubelet's TCP probes). The Kimi CLI itself runs inside the terminal session, not in the pod log |
| `webui` pod     | `./deploy.sh logs webui`                     | nginx access log: authenticated user, upstream path, status, user agent, and probe hits (`kube-probe`) |
| Cluster events  | `kubectl -n kimi-ai get events --sort-by=.lastTimestamp` | Scheduling, image pulls, evictions, probe failures                              |

![Pod logs](docs/screenshots/08-pod-logs-kimi-webui-ollama.png)

*Screenshot 8: `kubectl logs` for the `kimi`, `webui` and `ollama` pods. In the nginx log you can see `admin` requests to
`/ollama/api/tags` and `/kimi-api/state` (the UI polling) and `kube-probe` hits on `/healthz`. Client IPs and referrer
URLs were redacted before publishing.*

![Service logs](docs/screenshots/09-service-logs-kimi-ollama.png)

*Screenshot 9: `kubectl logs services/kimi` and `services/ollama` (kubectl resolves the service to one of its pods).*

> [!WARNING]
> **Privacy:** the nginx access log contains usernames, client IPs and referrers. Treat it as personal data when you ship
> or retain it, and redact it before sharing.

### 9.2 Recommended monitoring

The workload itself is lightweight; the realistic failure modes are **disk pressure, memory limits, and image loss**.

| Signal                    | Why it matters                                                                  | Example alert (PromQL, kube-state-metrics / kubelet)                                              |
|---------------------------|---------------------------------------------------------------------------------|---------------------------------------------------------------------------------------------------|
| Node `DiskPressure`       | Causes evictions and a `disk-pressure` taint (new pods stay `Pending`)          | `kube_node_status_condition{condition="DiskPressure",status="true"} == 1`                         |
| PVC usage                 | Pulling models fills `ollama-models`                                            | `kubelet_volume_stats_available_bytes{namespace="kimi-ai"} / kubelet_volume_stats_capacity_bytes{namespace="kimi-ai"} < 0.15` |
| Pod restarts / OOMKills   | Ollama is killed when a model exceeds its memory limit                          | `increase(kube_pod_container_status_restarts_total{namespace="kimi-ai"}[15m]) > 3` and `kube_pod_container_status_last_terminated_reason{reason="OOMKilled"}` |
| Pod not ready             | Probes failing                                                                  | `kube_pod_status_ready{namespace="kimi-ai",condition="false"} == 1`                               |
| Availability from outside | End-to-end reachability                                                         | Blackbox probe of `http://<node-ip>:30080/healthz` (unauthenticated by design)                    |
| Resource trends           | Right-size limits for the models you actually run                               | `container_memory_working_set_bytes{namespace="kimi-ai"}`, CPU via cAdvisor                       |

Practical recommendations:

- Install `metrics-server` so `kubectl top pods -n kimi-ai` and `kubectl top node` work.
- Ship logs to a central store (Loki, EFK, or your cloud's logging) with a retention policy; scrub or hash IPs.
- Model inference on CPU is slow by nature. Track request latency at the proxy if you need SLOs (for example
  by adding `$request_time` to the nginx `log_format`, or scraping nginx via a sidecar exporter).
- Alert on the **node**, not just the pods: on small nodes the disk is the first thing to run out.

---

## 10. Common operational commands

### `deploy.sh`

```bash
./deploy.sh build                 # build + load images
./deploy.sh deploy                # apply everything (idempotent; keeps the existing password)
./deploy.sh status                # pods, services, PVCs
./deploy.sh logs ollama           # also: kimi | webui   (follows the log)
./deploy.sh port-forward          # http://localhost:8080 (0.0.0.0:8080)
./deploy.sh delete                # remove webui + kimi; KEEPS ollama and BOTH volumes (models + workspace)
kubectl delete ns kimi-ai         # remove EVERYTHING, including the volumes and all data
```

### Day-to-day

```bash
# Restart a component
kubectl -n kimi-ai rollout restart deploy/kimi          # or ollama | webui

# Stop / start everything (keeps volumes)
kubectl -n kimi-ai scale deploy --all --replicas=0
kubectl -n kimi-ai scale deploy --all --replicas=1

# Shell into a pod
kubectl -n kimi-ai exec -it deploy/kimi -- bash
kubectl -n kimi-ai exec -it deploy/ollama -- bash

# Manage models from the CLI (same effect as the UI)
kubectl -n kimi-ai exec deploy/ollama -- ollama list
kubectl -n kimi-ai exec deploy/ollama -- ollama pull qwen2.5-coder:7b
kubectl -n kimi-ai exec deploy/ollama -- ollama rm qwen2.5-coder:7b

# Reset the web UI password (recreates the secret and restarts nginx)
WEBUI_PASS='a-strong-password' ./deploy.sh deploy

# Copy files in and out of the Kimi workspace
POD=$(kubectl -n kimi-ai get pod -l app=kimi -o jsonpath='{.items[0].metadata.name}')
kubectl -n kimi-ai cp ./local-file.txt "$POD":/workspace/local-file.txt
kubectl -n kimi-ai cp "$POD":/workspace/local-file.txt ./copy-back.txt
kubectl -n kimi-ai exec deploy/kimi -- ls -la /workspace

# Diagnose
kubectl -n kimi-ai describe pod -l app=ollama
kubectl -n kimi-ai get events --sort-by=.lastTimestamp | tail -20
kubectl describe node | grep -E "Taints|Pressure|Allocated" -A3
```

### Backup and restore

The **workspace** (your code and Kimi's selected model) is the data worth backing up. Models are re-downloadable.

```bash
# Backup
kubectl -n kimi-ai exec deploy/kimi -- tar czf - -C / workspace > workspace-$(date +%F).tgz

# Restore into a running pod
kubectl -n kimi-ai exec -i deploy/kimi -- tar xzf - -C / < workspace-YYYY-MM-DD.tgz
```

With the `local-path` provisioner the volume data sits on the node (by default under
`/opt/local-path-provisioner/`), so it is **not** protected against loss of that node. Use a StorageClass with replication or
snapshots for anything you care about.

---

## 11. Security considerations

> [!CAUTION]
> **Read this before exposing the UI to anyone.** The web UI gives authenticated users an interactive shell in the `kimi`
> container, as `root`, and the agent can run commands there.

### What is in place

- **Authentication on every route.** nginx enforces HTTP basic auth on the UI, the terminal (WebSocket), the Ollama API and
  the control API. Only `/healthz` is open (for the readiness probe).
- **Internal services are not exposed.** `ollama` and `kimi` are `ClusterIP`; the only way in from outside is through nginx.
- **Generated password, hashed at rest.** `deploy.sh` generates a 16-character password, stores only an `apr1` hash
  in the `webui-auth` Secret, and prints the plaintext once. No credentials are stored in this repository.
- **No Kubernetes API access from pods.** `automountServiceAccountToken: false` on all pods, and `enableServiceLinks: false`.
- **Input validation.** The control API only accepts model names matching `^[A-Za-z0-9._:/@-]+$` that are installed in Ollama.
- **Resource limits** on every container.

### Known gaps and hardening recommendations

| Gap                                              | Recommendation                                                                                          |
|--------------------------------------------------|---------------------------------------------------------------------------------------------------------|
| **Plain HTTP.** Basic auth credentials are sent unencrypted over the NodePort | Terminate TLS in front: an Ingress with cert-manager, or a cloud load balancer. Do **not** expose `30080` to the internet as is. (Platforms such as Killercoda put their own HTTPS proxy in front.) |
| Single shared account, no brute-force protection | Put an auth proxy / SSO (oauth2-proxy) or IP allow-list in front; add nginx `limit_req`                  |
| Containers run as `root`                         | Build a non-root user into the images and set `runAsNonRoot` / `securityContext` where compatible        |
| No NetworkPolicy                                 | Allow ingress to `ollama`/`kimi` only from `webui`, and egress from `kimi` only to `ollama` + needed hosts (supported by Cilium/Calico) |
| `OLLAMA_ORIGINS="*"`                             | Acceptable only because Ollama is cluster-internal behind the proxy; tighten if you ever expose it       |
| Image supply chain: installers fetched at build time (`code.kimi.com`, `ollama.com`) and unpinned `latest` | Pin versions/tags, mirror artifacts internally, scan images (Trivy/Grype), sign them                |
| Agent can execute arbitrary commands and reach the network | Treat the `kimi` pod as untrusted: separate namespace/node pool, egress restrictions, no secrets mounted, no cloud credentials on the node |
| nginx logs contain user/IP data                  | Define retention and scrubbing for centralized logs                                                      |
| Secrets in the shell history of `deploy.sh WEBUI_PASS=...` | Read the password from a file/secret manager instead of inline                                         |

### Credential rotation

```bash
WEBUI_PASS="$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c 20)" ./deploy.sh deploy
```

`deploy` prints the `>>> Web UI login: ...` line whenever it (re)creates the secret, so note the new password from the
output and clear your terminal history afterwards. Existing browser sessions will be asked to log in again.

---

## 12. Troubleshooting guide

Start with:

```bash
kubectl -n kimi-ai get pods
kubectl -n kimi-ai get events --sort-by=.lastTimestamp | tail -20
kubectl describe node | grep -E "Taints|Pressure"
df -h /
```

| Symptom | Likely cause | Fix |
|---------|--------------|-----|
| Build: `apt-get update` stalls, `Ign:` lines, ~30 s per file, 15+ min builds | Docker bridge network/MTU problem towards the Ubuntu mirrors (a mirror alone does not fix it) | Builds already use `--network=host`. Verify with the pre-flight check in [3.2](#32-before-running-the-script-network-pre-flight-check). Optionally `APT_MIRROR=http://in.archive.ubuntu.com/ubuntu ./deploy.sh build` |
| Build is slow even on host network | Slow route to `code.kimi.com` or `ollama.com` | Read the per-step timings (`--progress=plain`); retry later; mirror the artifact internally |
| `kimi` pod `ErrImagePull` / `ImagePullBackOff` for `kimi-code` | Image was never imported, or was garbage-collected by the kubelet under disk pressure | `./deploy.sh build` (re-imports), then `kubectl -n kimi-ai delete pod -l app=kimi` |
| `ctr: command not found` / import step fails | Not a containerd node, or `ctr` missing | Use `LOAD=push` with a registry, or `LOAD=kind` / `LOAD=minikube` |
| Import to another node fails | `ssh`/`scp` between nodes not allowed | Copy the tar and run `ctr -n k8s.io images import <tar>` on that node manually, or use a registry |
| Pods `Pending`, node has `node.kubernetes.io/disk-pressure` taint | Node disk almost full | Free space ([4.3](#43-free-disk-space-if-needed)); the taint clears minutes after usage drops; then delete the Pending pods so they reschedule |
| Pod `Evicted` / `ContainerStatusUnknown`, event `low on resource: ephemeral-storage` or `no space left on device` | Disk exhausted while pulling/unpacking an image (typically the **official** `ollama/ollama` image with GPU libraries) | Use the default slim `ollama-cpu` image; free disk; keep ≥ 1 GB free at all times |
| `Insufficient cpu` (`FailedScheduling`) | Node CPU already reserved by system pods | These manifests set no CPU requests; remove any you added. Check `kubectl describe node` → *Allocated resources* |
| `Insufficient memory` / Ollama `OOMKilled` | Model larger than the Ollama memory limit or node RAM | Use a smaller/quantized model, or raise `limits.memory` in `k8s/10-ollama.yaml` |
| PVC `Pending` | No default StorageClass, or `local-path` waiting for the pod (`WaitForPodScheduled`) | `kubectl get sc`; install/mark a default ([4.2](#42-verify-the-cluster-and-tooling)). `WaitForPodScheduled` resolves once the pod is scheduled |
| Browser keeps asking for a password / `401` | Wrong or forgotten password | `WEBUI_PASS='new' ./deploy.sh deploy` |
| `502 Bad Gateway` on `/terminal/`, `/ollama/` or `/kimi-api/` | Upstream pod not ready or restarting | `kubectl -n kimi-ai get pods`; `./deploy.sh logs kimi` / `ollama` |
| Status pill red: "Ollama unreachable" | Ollama still starting or pulling the default model | `./deploy.sh logs ollama`; wait for readiness |
| Models tab empty | Default model still downloading | `./deploy.sh logs ollama` (progress is in the pod log) |
| *Use in Kimi* shows "model … is not installed - pull it first" | Selected model is not in Ollama | Pull it first (Models tab) |
| Pull fails with `no space left on device` | `ollama-models` volume or node disk full | Delete unused models; enlarge the PVC; free node disk |
| Terminal opens a bash prompt instead of Kimi | `kimi` binary not on `PATH` or named differently | Set `KIMI_CMD` in `k8s/20-kimi.yaml`; rebuild the image if the installer failed |
| Model switch has no effect | Session not restarted | Click **Restart Kimi session** (the config is regenerated on each new terminal session) |
| Very slow answers | CPU-only inference; first request loads the model into RAM | Expected on small nodes. Use a smaller model; keep `OLLAMA_KEEP_ALIVE` high; add CPU/GPU |
| UI changes not visible after editing `web/` | ConfigMap is mounted via `subPath` (no live reload) | `./deploy.sh deploy` (updates the ConfigMap and restarts nginx), then hard-refresh the browser |
| `./deploy.sh deploy` times out at 300 s on `ollama` | Image import not done, or node under pressure | Resources are already applied; check pod events, fix, then re-run `deploy` (safe to repeat) |

---

## 13. Upgrade and maintenance procedures

The pods are stateless except for the two volumes, so upgrades are image swaps. `ollama` and `kimi` use the `Recreate`
strategy (ReadWriteOnce volumes), so each has a **short outage** while it restarts; the web UI stays up.

### 13.1 Upgrade Kimi Code and/or Ollama

New releases are picked up by rebuilding **without cache** (the install layers are otherwise reused) and rolling out under a
new, unique tag:

```bash
cd ~/kimi-k8s
git pull
df -h / | tail -1                                   # make sure there is headroom (>= 5 GB)

export TAG=$(date +%Y%m%d)
export KIMI_IMAGE=kimi-code:$TAG
export OLLAMA_CPU_IMAGE=ollama-cpu:$TAG

NOCACHE=1 ./deploy.sh build                         # rebuild both images, import into containerd
./deploy.sh deploy                                  # new tag in the Deployments → replacement; waits for the rollouts
```

Then run the [health checklist](#72-health-check-checklist). Models and the workspace are untouched because they live on PVCs.

**Rollback** (works while the previous image is still on the node):

```bash
kubectl -n kimi-ai rollout undo deploy/kimi
kubectl -n kimi-ai rollout undo deploy/ollama
```

### 13.2 Update the web UI or nginx config

Edit `web/index.html` or `web/nginx.conf`, then:

```bash
./deploy.sh deploy        # recreates the ConfigMap and restarts the nginx pod
```

To change the nginx image version, edit `image: nginx:1.27-alpine` in `k8s/30-webui.yaml` and re-run `deploy`.

### 13.3 Model lifecycle

- Add, remove and switch models from the UI (or `ollama pull|rm`). Remove models you no longer use to reclaim space.
- A model update is just a re-pull of the same name (`ollama pull <name>`).
- Resizing the model volume: set a larger `storage:` **before** first deploy, or use a StorageClass that supports expansion.

### 13.4 Disk and image hygiene (recurring)

```bash
docker builder prune -af        # Docker build cache (deploy.sh already does this after import)
docker image prune -af          # old locally built images
crictl rmi --prune              # unused images in containerd
kubectl -n kimi-ai exec deploy/ollama -- ollama list   # review model sizes
```

Keep at least 1 GB free (preferably several) so the kubelet never starts evicting pods or removing images.

### 13.5 Maintenance checklist

| Frequency   | Task                                                                                           |
|-------------|------------------------------------------------------------------------------------------------|
| Each deploy | Run the health checklist ([7.2](#72-health-check-checklist)); confirm no restarts, `DiskPressure False` |
| Weekly      | Check free disk and PVC usage; prune old images/models; review restarts and events             |
| Monthly     | Rebuild with `NOCACHE=1` for new Kimi/Ollama releases and base-image security fixes; scan images |
| Quarterly   | Rotate the web UI password; review exposure (TLS, allow-lists, NetworkPolicy); test backup/restore of `/workspace` |

### 13.6 Uninstall

```bash
./deploy.sh delete               # keep models + workspace
kubectl delete ns kimi-ai        # remove everything including all data
docker rmi kimi-code:latest ollama-cpu:latest      # optional, local images
```

---

## 14. Known limitations

- **Single replica, no HA.** Each component runs once; `ollama` and `kimi` restart with a brief outage on every change.
- **CPU inference is slow**, and small models (e.g. 1.5B) handle Kimi's tool calling poorly. Use a larger model if the
  node has the RAM, or a GPU node with the official Ollama image.
- **Kimi's own state is not persisted.** Only `/workspace` (and the selected model in `/workspace/.kimi-model`) is on a
  volume. Sessions and any state under `/root/.kimi-code` are lost when the `kimi` pod restarts.
- **Images use `latest` upstream artifacts at build time**, so two builds on different days can differ.
- **HTTP basic auth over plain HTTP** is a lab-grade access control (see [Security](#11-security-considerations)).
- **Containerd image import assumes `ctr` and SSH access** between nodes; otherwise use a registry.
- **amd64 is the tested architecture.** The Ollama Dockerfile derives the archive name from `dpkg --print-architecture`,
  but arm64 builds were not exercised.

---

## 15. Appendix: screenshot index

All screenshots are from the validation run; secrets (generated password, client IPs, public hostname) are redacted.

| # | File | Shows |
|---|------|-------|
| 1 | [`01-preflight-apt-network-test.png`](docs/screenshots/01-preflight-apt-network-test.png) | Project generation and the pre-flight `apt-get update` network test |
| 2 | [`02-build-import-and-deploy.png`](docs/screenshots/02-build-import-and-deploy.png) | Image import into containerd and `./deploy.sh deploy` rollout |
| 3 | [`03-kubectl-get-all.png`](docs/screenshots/03-kubectl-get-all.png) | All pods Running, services, deployments, images |
| 4 | [`04-web-ui-kimi-terminal.png`](docs/screenshots/04-web-ui-kimi-terminal.png) | Kimi Code in the browser using the local Ollama model |
| 5 | [`05-web-ui-models.png`](docs/screenshots/05-web-ui-models.png) | Model manager: installed models, *Use in Kimi*, *Delete* |
| 6 | [`06-web-ui-model-pull-suggestions.png`](docs/screenshots/06-web-ui-model-pull-suggestions.png) | Pulling a new model; suggestion list |
| 7 | [`07-web-ui-chat.png`](docs/screenshots/07-web-ui-chat.png) | Streaming chat with the model |
| 8 | [`08-pod-logs-kimi-webui-ollama.png`](docs/screenshots/08-pod-logs-kimi-webui-ollama.png) | Pod logs for `kimi`, `webui` (nginx) and `ollama` |
| 9 | [`09-service-logs-kimi-ollama.png`](docs/screenshots/09-service-logs-kimi-ollama.png) | Logs via `services/kimi` and `services/ollama` |

---

## 16. Roadmap, contributing and license

### Roadmap

Ideas that follow from the [known limitations](#14-known-limitations) and the
[security gaps](#11-security-considerations):

- [ ] Ingress + cert-manager example for TLS termination
- [ ] NetworkPolicy manifests (allow only `webui` to reach `kimi` / `ollama`)
- [ ] Non-root container images and a hardened `securityContext`
- [ ] Persist Kimi's own state (`/root/.kimi-code`) on the workspace volume
- [ ] Kustomize overlays or a Helm chart (dev, GPU)
- [ ] Pin and checksum-verify upstream artifacts for reproducible builds
- [ ] Prometheus metrics and a Grafana dashboard for the proxy

### Contributing

Issues and pull requests are welcome. Please keep changes small and focused, run `bash -n` on shell scripts, test on a
throwaway cluster, and redact secrets, IPs and hostnames from any logs or screenshots you attach.

### License

No license has been chosen yet; until one is added, all rights are reserved by the author.

### Credits

Maintained by [@AltamashQureshi](https://github.com/AltamashQureshi). Kimi Code is installed with the vendor's script
(`https://code.kimi.com/kimi-code/install.sh`) and Ollama is downloaded from `ollama.com`; this project integrates those
tools and is not affiliated with either vendor.
