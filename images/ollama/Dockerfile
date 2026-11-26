FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive

ARG APT_MIRROR=""
RUN set -eux; \
    printf 'Acquire::ForceIPv4 "true";\nAcquire::Retries "3";\nAcquire::http::Timeout "15";\nAcquire::https::Timeout "15";\n' > /etc/apt/apt.conf.d/99fast; \
    if [ -n "$APT_MIRROR" ]; then \
      sed -i "s|http://archive.ubuntu.com/ubuntu|$APT_MIRROR|g; s|http://security.ubuntu.com/ubuntu|$APT_MIRROR|g" /etc/apt/sources.list.d/ubuntu.sources; \
    fi; \
    apt-get update; \
    apt-get install -y --no-install-recommends curl ca-certificates zstd; \
    rm -rf /var/lib/apt/lists/*

# Stream the official release and skip every GPU (CUDA/ROCm) file while extracting,
# so those files are never written to disk. Layout: bin/ollama + lib/ollama/...
RUN set -eux; \
    ARCH="$(dpkg --print-architecture)"; \
    curl -fsSL "https://ollama.com/download/ollama-linux-${ARCH}.tar.zst" \
      | tar -x --zstd -C /usr --exclude='*cuda*' --exclude='*rocm*' -f -; \
    ollama --version; \
    du -sh /usr/lib/ollama /usr/bin/ollama

ENV OLLAMA_HOST=0.0.0.0:11434
EXPOSE 11434
ENTRYPOINT ["/usr/bin/ollama"]
CMD ["serve"]
