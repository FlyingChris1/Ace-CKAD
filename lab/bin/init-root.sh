#!/bin/bash
# Baut /root auf beiden Nodes frisch auf: Dotfiles, SSH-Schlüssel und (controlplane) kubeconfig.
set -eu
cp -a /usr/local/lib/ace/skel/. /root/
mkdir -p -m 700 /root/.ssh
cp /shared/id_ed25519 /root/.ssh/id_ed25519
cp /shared/id_ed25519.pub /root/.ssh/authorized_keys
printf 'Host controlplane node01\n  StrictHostKeyChecking no\n  UserKnownHostsFile /dev/null\n  LogLevel ERROR\n' > /root/.ssh/config
chmod 600 /root/.ssh/*
chmod 644 /root/.bashrc /root/.profile /root/.vimrc /root/.tmux.conf
if [ -f /etc/rancher/k3s/k3s.yaml ]; then
  install -D -m 600 /etc/rancher/k3s/k3s.yaml /root/.kube/config
fi
chown -R root:root /root
