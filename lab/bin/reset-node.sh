#!/bin/bash
# Setzt Dateien, Prozesse und Container eines Nodes zurück (läuft auf beiden Nodes).
set -u
ACE=/usr/local/lib/ace
# Alles beenden, was aus einem Lab-Terminal gestartet wurde (auch nohup/port-forward im Hintergrund).
for e in /proc/[0-9]*/environ; do
  if tr '\0' '\n' < "$e" 2>/dev/null | grep -qx 'ACE_LAB_SHELL=1'; then
    p=${e#/proc/}; kill -9 "${p%/environ}" 2>/dev/null
  fi
done
if [ -S /run/docker.sock ] || [ -S /var/run/docker.sock ]; then
  docker ps -aq | xargs -r docker rm -fv >/dev/null 2>&1
  docker images --format '{{.Repository}}:{{.Tag}} {{.ID}}' | grep -v '^moby/buildkit' | awk '{print $2}' | sort -u | xargs -r docker rmi -f >/dev/null 2>&1
  docker volume prune -af >/dev/null 2>&1
  docker network prune -f >/dev/null 2>&1
fi
if [ -n "$(podman ps -aq 2>/dev/null)$(podman images -aq 2>/dev/null)" ]; then
  podman rm -fa -t 0 >/dev/null 2>&1; podman rmi -fa >/dev/null 2>&1; podman volume prune -f >/dev/null 2>&1
fi
cd /
for d in /root /opt /home /srv /tmp /var/tmp; do find "$d" -mindepth 1 -delete 2>/dev/null; done
# Aufgaben legen teils eigene Verzeichnisse direkt unter / an.
ls -A / | grep -vxF -f "$ACE/rootdirs.txt" | grep -vxE 'shared|data|\.dockerenv' | while read -r d; do rm -rf --one-file-system "/${d:?}"; done
ls /usr/local/bin | grep -vxF -f "$ACE/usr-local-bin.txt" | while read -r f; do rm -f "/usr/local/bin/${f:?}"; done
cat /var/log/ace/hosts.orig > /etc/hosts
"$ACE/bin/init-root.sh"
