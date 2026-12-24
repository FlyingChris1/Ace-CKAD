# Ace-CKAD

Lokale Übungsumgebung für das CKAD-Examen, aufgebaut wie ein Killercoda-Lab: links die Aufgabe, rechts ein
echtes Terminal auf einem Kubernetes-Cluster mit zwei Nodes. Enthalten sind alle 65 Aufgaben aus
[omkar-shelke25/ckad-killercoda](https://github.com/omkar-shelke25/ckad-killercoda).

## Starten

Voraussetzung: Docker Desktop mit etwa 6 GB freiem RAM, außerdem Internet für Images und Helm-Charts.

`start.cmd` doppelklicken oder:

```powershell
docker compose up -d --build --wait
```

Danach <http://localhost:8088> öffnen. Der erste Start baut das Image und dauert einige Minuten, spätere Starts
unter einer Minute. Einen anderen Port setzt du mit `ACE_PORT=9000` in einer Datei `.env`.

| Zweck | Befehl |
|---|---|
| Anhalten (Stand bleibt) | `docker compose stop` |
| Alles löschen, auch Fortschritt und Image-Cache | `docker compose down -v` |

## Bedienung

- **Aufgabe wählen:** über die Startseite oder die Auswahlliste oben. Es ist immer genau eine Aufgabe aktiv,
  ein Wechsel setzt den Cluster zurück.
- **Restart** stellt die Ausgangslage her: Namespaces, clusterweite Objekte, Dateien, `/etc/hosts` sowie Docker-
  und Podman-Daten auf beiden Nodes werden zurückgesetzt, danach läuft das Setup der Aufgabe erneut.
- **Check** prüft die Lösung und listet auf, was falsch ist und was schon stimmt. Die Meldungen sind wie die
  Aufgaben auf Englisch.

### Terminal

Eine echte Bash als root auf `controlplane`, `ssh node01` führt auf den zweiten Node. Dabei sind `kubectl`
(Alias `k`, mit Tab-Vervollständigung), `helm`, `docker`, `podman`, `vim`, `nano`, `tmux`, `jq` und `yq`.
Sitzungen überleben ein Neuladen der Seite.

| Taste | Wirkung |
|---|---|
| Pfeiltasten, Strg+R, Strg+A/E/W/U/K, Alt+B/F, Tab, Strg+C/D/Z/L | wie in jedem Linux-Terminal |
| Strg+Shift+C / Strg+Shift+V (auch Strg+Einfg / Shift+Einfg) | Kopieren / Einfügen |
| Strg+Shift+F | Im Terminal suchen |

**Strg+W, Strg+T und Strg+N** behält der Browser im normalen Tab für sich. Im **Vollbild** (Knopf über dem
Terminal, Chrome oder Edge) oder im eigenen Fenster mit `start.cmd app` kommen sie im Terminal an.

## Aufbau

| Pfad | Inhalt |
|---|---|
| `compose.yaml`, `Dockerfile` | Zwei Container: `controlplane` (172.30.1.2) und `node01` (172.30.2.2), jeweils K3s |
| `lab/` | Start der Nodes und Zurücksetzen (`bin/reset.sh`) |
| `app/` | Node.js-Server und Oberfläche (xterm.js) |
| `scenarios/` | Die Aufgaben, MIT-Lizenz siehe `scenarios/LICENSE` |
| `tests/` | Automatischer Test aller Aufgaben |

Eine eigene Aufgabe besteht aus einem Ordner in `scenarios/` mit denselben Dateien wie die vorhandenen und einem
Eintrag in `scenarios/catalog.json`.

### Was der Check bewertet

Es zählt das Ergebnis, nicht der Weg aus der Musterlösung. Gleichwertig sind zum Beispiel `envFrom` und einzelne
`secretKeyRef`, `command` und `args`, `matchLabels` und `matchExpressions`, Ports per Nummer oder Name und auf mehrere
Regeln verteilte RBAC-Rechte. Nur was die Aufgabe ausdrücklich vorgibt (Namen, Images, Werte, ein bestimmter Weg), muss
genau so vorhanden sein. Zu weit gefasste Rechte oder NetworkPolicies gelten als falsch.

Die gemeinsame Auswertung steht in `scenarios/_lib/`. Nach Änderungen an den Aufgaben `start.cmd` erneut ausführen.

### Änderungen an den Originalaufgaben

Stand der Vorlage: Commit `1352a12`. Einige Aufgaben waren dort fehlerhaft oder liefen lokal nicht:

| Aufgabe | Änderung |
|---|---|
| `Cross-namespace-Binding` | Die Prüfung legte die Lösung selbst an und bestand immer. Sie ist neu geschrieben. |
| `qos-scenario` | Eine teilweise richtige Lösung gilt nicht mehr als bestanden. |
| `Secrets-Management` | Die Prüfung konnte nie bestehen (8 statt 7 Punkte). `DB_HOST` darf im Klartext bleiben oder aus dem Secret kommen, Tippfehler in der Musterlösung sind behoben. |
| `docker-build-image` | Mindestgröße des Image-Archivs 10 statt 50 MB, weil Docker heute komprimiert exportiert. |
| `Ingress-Route-api-video`, `fix-Ingress-paths` | Traefik-Chart auf eine feste Version gesetzt, Zugriff über NodePort. |
| `tls-ingress`, `configure-ingress-node-app-terminal` | Das Setup wartet, bis MetalLB bereit ist. |
| `cron-postgrep` | Der Befehl im Aufgabentext hatte keine Anführungszeichen um das Skript und gab so nur eine Leerzeile aus. |
| `podman-build`, `delta-ray-cj` | Der Check ergänzt fehlende Teile der Lösung nicht mehr selbst. |
| `fix-deployment-with-quota` | Alle 3 Replicas müssen laufen, vorher reichte eine. |
| `complex-pod-communication`, `Blue-Green` | Kleine Korrekturen an Ausgabe und Text. |

### Testen

```powershell
node tests/run.mjs                # alle Aufgaben
node tests/run.mjs Blue-Green     # einzelne
node tests/run.mjs --variants     # andere richtige und bewusst falsche Lösungen
```

Für jede Aufgabe gilt: Ohne Lösung muss der Check scheitern, mit der Musterlösung muss er bestehen. Der Lauf setzt
die gerade aktive Aufgabe zurück.

### Sicherheit

Die Container laufen privilegiert, weil darin Kubernetes, Docker und Podman arbeiten. Die Seite ist nur über
`localhost` erreichbar und weist Anfragen fremder Webseiten ab. Gib den Port nicht ins Netzwerk frei: Wer ihn
erreicht, hat eine Root-Shell.
