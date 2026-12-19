# syntax=docker/dockerfile:1
ARG K3S_VERSION=v1.35.12-k3s1

FROM rancher/k3s:${K3S_VERSION} AS k3s

FROM node:24-bookworm AS app
WORKDIR /app
COPY app/package.json app/package-lock.json ./
RUN npm ci --omit=dev
COPY app/ ./

FROM ubuntu:24.04
ARG HELM_VERSION=v3.22.2
ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8 LC_ALL=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends \
      bash-completion bind9-host ca-certificates conntrack curl dnsmasq-base dnsutils docker.io docker-buildx \
      file fuse-overlayfs gettext-base git htop iproute2 iptables iputils-ping jq kmod less lsof \
      man-db nano ncurses-term netcat-openbsd net-tools nftables openssh-client openssh-server \
      openssl podman procps psmisc python3 python3-yaml rsync screen socat strace sudo tini tmux \
      traceroute tree unzip vim wget xz-utils yq zip \
 && rm -rf /var/lib/apt/lists/*

# K3s bringt kubelet, containerd und CNI mit; kubectl kommt passend dazu als Original-Binary.
# Eigenes Verzeichnis, damit sich dessen containerd/runc nicht mit denen von Docker mischen.
COPY --from=k3s /bin/ /usr/local/lib/k3s/
RUN set -eu; \
    arch="$(dpkg --print-architecture)"; \
    ver="$(/usr/local/lib/k3s/k3s --version | sed -n '1s/.* \(v[0-9.]*\)+.*/\1/p')"; \
    curl -fsSLo /usr/local/bin/kubectl "https://dl.k8s.io/release/${ver}/bin/linux/${arch}/kubectl"; \
    echo "$(curl -fsSL "https://dl.k8s.io/release/${ver}/bin/linux/${arch}/kubectl.sha256")  /usr/local/bin/kubectl" | sha256sum -c -; \
    chmod +x /usr/local/bin/kubectl; printf '#!/bin/sh\nexec /usr/local/lib/k3s/crictl --runtime-endpoint unix:///run/k3s/containerd/containerd.sock "$@"\n' > /usr/local/bin/crictl; chmod +x /usr/local/bin/crictl; \
    curl -fsSL "https://get.helm.sh/helm-${HELM_VERSION}-linux-${arch}.tar.gz" | tar xz -C /usr/local/bin --strip-components=1 "linux-${arch}/helm"; \
    kubectl completion bash > /etc/bash_completion.d/kubectl; \
    helm completion bash > /etc/bash_completion.d/helm

COPY --from=app /usr/local/bin/node /usr/local/lib/ace/node
COPY --from=app /app /usr/local/lib/ace/app
COPY lab/containers/ /etc/containers/
COPY lab/skel/ /usr/local/lib/ace/skel/
COPY lab/bin/ /usr/local/lib/ace/bin/
COPY scenarios/ /usr/local/lib/ace/scenarios/
RUN chmod +x /usr/local/lib/ace/bin/*.sh \
 && ls /usr/local/bin > /usr/local/lib/ace/usr-local-bin.txt \
 && ls -A / > /usr/local/lib/ace/rootdirs.txt

ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/usr/local/lib/ace/bin/entrypoint.sh"]
