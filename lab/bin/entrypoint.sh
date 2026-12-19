#!/bin/bash
# Startet einen Lab-Node (ROLE=server|agent): sshd, K3s und auf controlplane zusätzlich Docker + Web-App.
set -u
ACE=/usr/local/lib/ace
mkdir -p /var/log/ace /run/sshd
log(){ echo "[ace] $*"; }

# cgroup v2: Prozesse aus der Wurzel verschieben, damit kubelet Controller delegieren darf.
if [ -f /sys/fs/cgroup/cgroup.controllers ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 < /sys/fs/cgroup/cgroup.procs > /sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e 's/ / +/g' -e 's/^/+/' /sys/fs/cgroup/cgroup.controllers > /sys/fs/cgroup/cgroup.subtree_control || true
fi
mount --make-rshared /
# WSL2-Standard (128) reicht für viele Pods nicht.
[ "$(cat /proc/sys/fs/inotify/max_user_instances)" -ge 1024 ] || sysctl -qw fs.inotify.max_user_instances=1024 || true

# Das Node-Passwort muss ein Neuerstellen des Containers überleben, sonst lehnt der Server den Node ab.
mkdir -p /var/lib/rancher/node-etc /etc/rancher
ln -sfn /var/lib/rancher/node-etc /etc/rancher/node

if [ "$ROLE" = server ]; then
  [ -s /shared/token ] || openssl rand -hex 24 > /shared/token
  [ -s /shared/id_ed25519.pub ] || ssh-keygen -q -t ed25519 -N '' -C ace-ckad -f /shared/id_ed25519
else
  until [ -s /shared/token ] && [ -s /shared/id_ed25519.pub ]; do sleep 0.5; done
fi
grep -q ' node01$' /etc/hosts || printf '172.30.1.2 controlplane\n172.30.2.2 node01\n' >> /etc/hosts
[ -f /var/log/ace/hosts.orig ] || cp /etc/hosts /var/log/ace/hosts.orig

# Neustart-Schleife: stirbt ein Dienst, kommt er wieder. --default-signal, weil Hintergrundjobs SIGINT
# ignoriert erben und Strg+C sonst in den Lab-Terminals wirkungslos wäre.
supervise(){ local name=$1; shift; ( while :; do env --default-signal "$@" >> "/var/log/ace/$name.log" 2>&1; log "$name beendet ($?), Neustart"; sleep 2; done ) & }

# Dockers DNS (127.0.0.11) ist aus Pods nicht erreichbar. Der Forwarder reicht ihn weiter,
# damit im Cluster derselbe DNS gilt wie auf dem Rechner (VPN, Firmennetz).
NODE_IP=$([ "$ROLE" = server ] && echo 172.30.1.2 || echo 172.30.2.2)
echo "nameserver $NODE_IP" > /etc/ace-resolv.conf
supervise dns dnsmasq -k --no-resolv --no-hosts --server=127.0.0.11 --listen-address="$NODE_IP" --bind-interfaces --port=53 --pid-file=

[ -d /root/.ssh ] || "$ACE/bin/init-root.sh"
supervise sshd /usr/sbin/sshd -D -e

COMMON=(--resolv-conf /etc/ace-resolv.conf --token-file /shared/token --kube-proxy-arg=conntrack-max-per-core=0 --kubelet-arg=eviction-hard=nodefs.available\<1%,imagefs.available\<1%,memory.available\<100Mi)
if [ "$ROLE" = server ]; then
  supervise dockerd dockerd --dns "$NODE_IP"
  supervise k3s env PATH="/usr/local/lib/k3s:$PATH" k3s server --node-name controlplane --node-ip "$NODE_IP" --flannel-backend host-gw \
    --disable traefik,servicelb --disable-cloud-controller --disable-helm-controller "${COMMON[@]}"
  ( "$ACE/bin/baseline.sh" >> /var/log/ace/baseline.log 2>&1 ) &
  supervise web "$ACE/node" "$ACE/app/server.js"
else
  supervise k3s env PATH="/usr/local/lib/k3s:$PATH" k3s agent --server https://172.30.1.2:6443 --node-name node01 --node-ip "$NODE_IP" "${COMMON[@]}"
fi
trap 'exit 0' TERM INT
wait
