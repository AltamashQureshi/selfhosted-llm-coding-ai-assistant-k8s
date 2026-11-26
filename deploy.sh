#!/usr/bin/env bash
# ./deploy.sh build | deploy | status | logs <ollama|kimi|webui> | port-forward | delete
set -euo pipefail
cd "$(dirname "$0")"

NS="${NS:-kimi-ai}"
KIMI_IMAGE="${KIMI_IMAGE:-kimi-code:latest}"   # e.g. registry.example.com/team/kimi-code:1.0
OLLAMA_CPU_IMAGE="${OLLAMA_CPU_IMAGE:-ollama-cpu:latest}"   # slim CPU-only image built from images/ollama
OLLAMA_IMAGE="${OLLAMA_IMAGE:-$OLLAMA_CPU_IMAGE}"            # what the cluster runs; ollama/ollama:latest = official (needs ~10GB disk)
LOAD="${LOAD:-}"                               # kind | minikube | push | (empty = local docker only)
WEBUI_USER="${WEBUI_USER:-admin}"
K="kubectl -n $NS"

case "${1:-help}" in
  build)
    # --progress=plain prints the time of every step, so you can see what is slow.
    # Do NOT add --no-cache: it re-downloads everything on every build.
    # --network=host: build steps use the VM's own network instead of Docker's bridge.
    # Fixes the MTU stalls (apt "Ign" lines, ~30s per file) seen on Killercoda/cloud VMs.
    # Set BUILD_NETWORK=default to turn it off.
    # NOCACHE=1 forces a full rebuild (needed to pick up new Kimi / Ollama releases).
    NC=""; if [ "${NOCACHE:-0}" = "1" ]; then NC="--no-cache"; fi
    DOCKER_BUILDKIT=1 docker build --progress=plain $NC \
      --network="${BUILD_NETWORK:-host}" \
      --build-arg APT_MIRROR="${APT_MIRROR:-}" -t "$KIMI_IMAGE" images/kimi
    IMAGES="$KIMI_IMAGE"
    if [ "${BUILD_OLLAMA:-1}" = "1" ]; then      # BUILD_OLLAMA=0 when using the official image
      DOCKER_BUILDKIT=1 docker build --progress=plain $NC \
        --network="${BUILD_NETWORK:-host}" \
        --build-arg APT_MIRROR="${APT_MIRROR:-}" -t "$OLLAMA_CPU_IMAGE" images/ollama
      IMAGES="$KIMI_IMAGE $OLLAMA_CPU_IMAGE"
    fi
    # Kubernetes on containerd (kubeadm, Killercoda) cannot see images built by Docker,
    # so auto-select "containerd" and import the image into every node.
    if [ -z "$LOAD" ] && command -v ctr >/dev/null 2>&1 && \
       kubectl get nodes -o jsonpath='{.items[0].status.nodeInfo.containerRuntimeVersion}' 2>/dev/null | grep -q '^containerd'; then
      LOAD=containerd
    fi
    case "$LOAD" in
      kind)     for i in $IMAGES; do kind load docker-image "$i"; done ;;
      minikube) for i in $IMAGES; do minikube image load "$i"; done ;;
      push)     for i in $IMAGES; do docker push "$i"; done ;;
      containerd)
        TAR=/tmp/kimi-images.tar
        docker save $IMAGES -o "$TAR"
        SSH_OPTS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
        for n in $(kubectl get nodes -o jsonpath='{.items[*].metadata.name}'); do
          echo ">>> importing image into node $n"
          if [ "$n" = "$(hostname)" ]; then
            ctr -n k8s.io images import "$TAR"
          else
            scp $SSH_OPTS "$TAR" "$n:$TAR" && ssh $SSH_OPTS "$n" "ctr -n k8s.io images import $TAR && rm -f $TAR"
          fi
        done
        rm -f "$TAR"
        docker builder prune -af >/dev/null 2>&1 || true   # keep the disk small
        df -h / | tail -1 ;;
      *)        echo "Image built locally only. For a remote cluster use LOAD=push KIMI_IMAGE=<registry>/kimi-code:tag" ;;
    esac ;;

  deploy)
    # The official ollama/ollama image bundles GPU libraries and needs ~10GB free to pull + unpack.
    # The default slim image (ollama-cpu) does not.
    FREE_KB="$(df --output=avail / | tail -1 | tr -d ' ')"
    case "$OLLAMA_IMAGE" in
      ollama/ollama*)
        if [ "${FREE_KB:-0}" -lt 10000000 ]; then
          echo "!! Only $((FREE_KB/1024/1024))GB free on / - the official ollama/ollama needs ~10GB (the kubelet evicts pods below ~1GB)."
          echo "   Use the default slim image instead (unset OLLAMA_IMAGE; run ./deploy.sh build)."
        fi ;;
    esac
    if ! node_img="$(kubectl get nodes -o jsonpath='{.items[0].status.images[*].names[*]}' 2>/dev/null)" || ! echo "$node_img" | grep -q "${KIMI_IMAGE%%:*}"; then
      echo "!! '$KIMI_IMAGE' is not on the node yet (or was garbage-collected) - run ./deploy.sh build first."
    fi
    if ! kubectl get sc -o jsonpath='{.items[*].metadata.annotations.storageclass\.kubernetes\.io/is-default-class}' | grep -q true; then
      echo "!! No default StorageClass - the PVCs would stay Pending. Install one first:"
      echo "   kubectl apply -f https://raw.githubusercontent.com/rancher/local-path-provisioner/v0.0.30/deploy/local-path-storage.yaml"
      echo "   kubectl patch sc local-path -p '{\"metadata\":{\"annotations\":{\"storageclass.kubernetes.io/is-default-class\":\"true\"}}}'"
    fi
    kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f -

    # login for the web UI (shell access!) - keep existing password unless WEBUI_PASS is given
    if [ -n "${WEBUI_PASS:-}" ] || ! $K get secret webui-auth >/dev/null 2>&1; then
      PASS="${WEBUI_PASS:-$(openssl rand -base64 18 | tr -dc 'A-Za-z0-9' | head -c 16)}"
      HASH="$(openssl passwd -apr1 "$PASS")"
      $K create secret generic webui-auth --from-literal=htpasswd="$WEBUI_USER:$HASH" \
        --dry-run=client -o yaml | $K apply -f -
      echo ">>> Web UI login:  $WEBUI_USER / $PASS"
    fi

    # OLLAMA_IMAGE=ollama/ollama:<tag> switches to the official image (GPU clusters / lots of disk)
    sed "s|__OLLAMA_IMAGE__|$OLLAMA_IMAGE|g" k8s/10-ollama.yaml | $K apply -f -
    sed "s|__KIMI_IMAGE__|$KIMI_IMAGE|g" k8s/20-kimi.yaml | $K apply -f -
    $K create configmap webui-files \
      --from-file=index.html=web/index.html --from-file=default.conf=web/nginx.conf \
      --dry-run=client -o yaml | $K apply -f -
    $K apply -f k8s/30-webui.yaml
    $K rollout restart deployment/webui >/dev/null

    $K rollout status deployment/ollama --timeout=300s
    $K rollout status deployment/kimi   --timeout=300s
    $K rollout status deployment/webui  --timeout=120s
    echo ""
    echo "Web UI:  http://<node-ip>:30080     (or: ./deploy.sh port-forward  ->  http://localhost:8080)"
    echo "Killercoda: top-right menu > Traffic/Ports > Custom Ports > 30080  (or run port-forward and use 8080)"
    echo "The default model is pulled in the background; watch: ./deploy.sh logs ollama" ;;

  status)       $K get pods,svc,pvc -o wide ;;
  logs)         $K logs -f "deploy/${2:?usage: ./deploy.sh logs <ollama|kimi|webui>}" ;;
  port-forward) echo "Listening on 0.0.0.0:8080 (Killercoda: menu > Traffic/Ports > port 8080)"
                $K port-forward --address 0.0.0.0 svc/webui 8080:80 ;;
  delete)
    # delete workloads by name (NOT with -f) so the PVCs - models and workspace - are kept
    $K delete deployment/webui service/webui deployment/kimi service/kimi configmap/webui-files --ignore-not-found
    echo "Ollama and both PVCs kept (models + workspace). Remove everything INCLUDING data with: kubectl delete ns $NS" ;;
  *) sed -n '2p' "$0"
     echo "Env: NS KIMI_IMAGE LOAD=kind|minikube|push APT_MIRROR OLLAMA_IMAGE BUILD_OLLAMA NOCACHE BUILD_NETWORK WEBUI_USER WEBUI_PASS" ;;
esac
