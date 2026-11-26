# Single stage, slowest layers first so code edits never re-run them.
# (No Ollama here - it runs in its own pod.)
FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
ENV PATH="/root/.kimi-code/bin:${PATH}"

# Layer 1: packages. --no-install-recommends avoids hundreds of MB of extras.
# ForceIPv4 + short timeouts stop apt from stalling ~40s per mirror on broken IPv6/slow
# routes. Optional mirror:  APT_MIRROR=http://in.archive.ubuntu.com/ubuntu ./deploy.sh build
ARG APT_MIRROR=""
RUN set -eux; \
    printf 'Acquire::ForceIPv4 "true";\nAcquire::Retries "3";\nAcquire::http::Timeout "15";\nAcquire::https::Timeout "15";\n' > /etc/apt/apt.conf.d/99fast; \
    if [ -n "$APT_MIRROR" ]; then \
      sed -i "s|http://archive.ubuntu.com/ubuntu|$APT_MIRROR|g; s|http://security.ubuntu.com/ubuntu|$APT_MIRROR|g" /etc/apt/sources.list.d/ubuntu.sources; \
    fi; \
    apt-get update; \
    apt-get install -y --no-install-recommends curl ca-certificates bash git jq ttyd python3; \
    rm -rf /var/lib/apt/lists/*

# Layer 2: Kimi Code (a single prebuilt binary, small download)
RUN curl -fsSL https://code.kimi.com/kimi-code/install.sh | KIMI_NO_MODIFY_PATH=1 bash

# Layer 3: our scripts (changes often, rebuilds in about a second)
COPY ctl.py /opt/kimi-ctl/ctl.py
COPY kimi-session /usr/local/bin/kimi-session
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/kimi-session /usr/local/bin/entrypoint.sh /opt/kimi-ctl/ctl.py \
    && mkdir -p /workspace

WORKDIR /workspace
EXPOSE 7681 8081
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
