// Andere Lösungswege, die technisch dasselbe ergeben (ok = Check muss bestehen), und falsche Lösungen
// (Text = Check muss scheitern und diese Meldung zeigen). Die Einträge einer Aufgabe laufen nacheinander nach einem Restart.
// f = kubectl replace --force, {{n}} = n-ter Codeblock der Musterlösung.
const ok = null;
const pod = (ns, name, spec) => `f <<'E'\napiVersion: v1\nkind: Pod\nmetadata: { name: ${name}, namespace: ${ns} }\nspec: ${spec}\nE\nkubectl -n ${ns} wait --for=condition=Ready pod/${name} --timeout=90s`;
const cron = (ns, name, spec, job) => `f <<'E'\napiVersion: batch/v1\nkind: CronJob\nmetadata: { name: ${name}, namespace: ${ns} }\nspec: { ${spec}, jobTemplate: { spec: ${job} } }\nE`;
const np = (ns, name, spec) => `f <<'E'\napiVersion: networking.k8s.io/v1\nkind: NetworkPolicy\nmetadata: { name: ${name}, namespace: ${ns} }\nspec: ${spec}\nE`;
const ing = (ns, name, spec, ann = '{}') => `f <<'E'\napiVersion: networking.k8s.io/v1\nkind: Ingress\nmetadata: { name: ${name}, namespace: ${ns}, annotations: ${ann} }\nspec: ${spec}\nE`;
const path = (p, svc, type = 'Prefix') => `{ path: "${p}", pathType: ${type}, backend: { service: { name: ${svc}, port: { number: 80 } } } }`;
const rule = (host, ...paths) => `{ host: ${host}, http: { paths: [${paths.join(', ')}] } }`;
const role = (kind, ns, name, rules) => `f <<'E'\napiVersion: rbac.authorization.k8s.io/v1\nkind: ${kind}\nmetadata: { name: ${name}${ns ? `, namespace: ${ns}` : ''} }\nrules: ${rules}\nE`;
const jsonPatch = (ns, ref, ops) => `kubectl -n ${ns} patch ${ref} --type=json -p='${ops}'`;

const secret = (...kv) => `kubectl -n banking delete secret db-secret --ignore-not-found; kubectl -n banking create secret generic db-secret ${kv.map((x) => `--from-literal=${x}`).join(' ')}`;
const bank = (env, envFrom = '[]') => `${jsonPatch('banking', 'deploy db-client', `[{"op":"add","path":"/spec/template/spec/containers/0/env","value":${env}},{"op":"add","path":"/spec/template/spec/containers/0/envFrom","value":${envFrom}}]`)}
kubectl -n banking rollout status deploy/db-client --timeout=90s`;
const host = '{"name":"DB_HOST","value":"sql-service"}';
const fromSecret = '[{"secretRef":{"name":"db-secret"}}]';
const keyRef = (name, key) => `{"name":"${name}","valueFrom":{"secretKeyRef":{"name":"db-secret","key":"${key}"}}}`;

const challenge = (schedule, c) => cron('batch', 'task-cron', `schedule: "${schedule}"`, `{ backoffLimit: 2, completions: 4, parallelism: 2, ttlSecondsAfterFinished: 120, activeDeadlineSeconds: 40, template: { spec: { restartPolicy: Never, containers: [{ name: task, ${c} }] } } }`);
const pg = (schedule, c) => cron('production', 'database-backup', `schedule: "${schedule}", concurrencyPolicy: Forbid, startingDeadlineSeconds: 120, successfulJobsHistoryLimit: 3, failedJobsHistoryLimit: 1`, `{ template: { spec: { restartPolicy: Never, containers: [{ name: db, image: "postgres:13-alpine", ${c} }] } } }`);
const pipeline = (c) => cron('batch', 'data-pipeline', `schedule: "0-59/10 * * * *", concurrencyPolicy: Forbid, successfulJobsHistoryLimit: 2, failedJobsHistoryLimit: 1`, `{ backoffLimit: 3, completions: 2, parallelism: 1, ttlSecondsAfterFinished: 90, activeDeadlineSeconds: 50, template: { spec: { restartPolicy: Never, containers: [{ name: r, image: "busybox:latest", ${c} }] } } }`);
const fin = (c) => cron('payment', 'db-backup', `schedule: "*/10 * * * *", startingDeadlineSeconds: 100, successfulJobsHistoryLimit: 3, failedJobsHistoryLimit: 1`, `{ template: { spec: { restartPolicy: OnFailure, containers: [{ name: b, image: busybox, ${c} }] } } }`)
  + '\nkubectl -n payment delete job manual-db-backup --ignore-not-found; kubectl -n payment create job manual-db-backup --from=cronjob/db-backup';

const deploy = (ns, name, count, labels, image) => `kubectl -n ${ns} delete deploy ${name} --ignore-not-found
kubectl apply -f - <<'E'
apiVersion: apps/v1
kind: Deployment
metadata: { name: ${name}, namespace: ${ns} }
spec:
  replicas: ${count}
  selector: { matchLabels: ${labels} }
  template:
    metadata: { labels: ${labels} }
    spec: { containers: [{ name: web, image: "${image}" }] }
E
kubectl -n ${ns} rollout status deploy/${name} --timeout=120s`;
const canary = (stable, count, image = 'nginx:1.20') => `kubectl scale deploy/frontend --replicas=${stable}\nkubectl rollout status deploy/frontend\n${deploy('default', 'frontend-canary', count, '{ app: frontend, version: v2 }', image)}`;

const label = (k, v) => `podSelector: { matchLabels: { ${k}: ${v} } }`;
const nsIs = (n) => `namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: ${n} } }`;
const dns = (egress, types = '[Ingress, Egress]') => np('netpol-demo2', 'deny-all-except-dns', `{ ${label('app', 'isolated')}, policyTypes: ${types}, egress: ${egress} }`);
const redis = (from) => np('jupiter', 'np-redis', `{ ${label('app', 'redis')}, policyTypes: [Ingress, Egress], ingress: [{ from: ${from}, ports: [{ port: 6379 }] }], egress: [{ ports: [{ port: 53, protocol: UDP }] }, { ports: [{ port: 53 }] }] }`);
const cross = (to) => np('netpol-demo9', 'external-target', `{ ${label('app', 'source')}, policyTypes: [Egress], egress: [{ to: ${to}, ports: [{ port: 80 }] }] }`);
const multi = (ingress) => np('netpol-demo8', 'allow-frontend-and-admin', `{ podSelector: { matchExpressions: [{ key: app, operator: In, values: [multi-port] }] }, ingress: ${ingress} }`);
const backend = (ingress, types = '[Ingress]') => np('netpol-demo1', 'allow-frontend', `{ ${label('app', 'backend')}, policyTypes: ${types}, ingress: ${ingress} }`);

const files = (mounts, volumes) => pod('default', 'web-pod', `{ containers: [{ name: web-pod, image: "nginx:1.29.0", volumeMounts: ${mounts} }], volumes: ${volumes} }`);
const appEnv = (env) => pod('default', 'app-pod', `{ containers: [{ name: app-pod, image: "nginx:1.29.0", ${env} }] }`);
const box = (name, sc) => `{ name: ${name}, image: "public.ecr.aws/docker/library/busybox:stable", command: [sleep, 1d], securityContext: ${sc} }`;
const twin = (a, b) => pod('sec-ctx', 'twin-uid', `{ securityContext: { runAsUser: 1000, fsGroup: 3000 }, containers: [${box('preproc', a)}, ${box('shipper', b)}] }`);
const quota = (res, more = '') => jsonPatch('payments-prod', 'deploy checkout-api', `[{"op":"add","path":"/spec/template/spec/containers/0/resources","value":${res}}${more}]`);

export default {
  'Secrets-Management': [
    ['envFrom mit secretRef', ok, `${secret('DB_USER=bankadmin', 'DB_PASS=securePass123')}\n${bank(`[${host}]`, fromSecret)}`],
    ['envFrom für alle drei Werte', ok, `${secret('DB_USER=bankadmin', 'DB_PASS=securePass123', 'DB_HOST=sql-service')}\n${bank('[]', fromSecret)}`],
    ['envFrom mit Präfix', ok, `${secret('USER=bankadmin', 'PASS=securePass123')}\n${bank(`[${host}]`, '[{"prefix":"DB_","secretRef":{"name":"db-secret"}}]')}`],
    ['secretKeyRef mit eigenen Schlüsselnamen', ok, `${secret('username=bankadmin', 'password=securePass123')}\n${bank(`[${host},${keyRef('DB_USER', 'username')},${keyRef('DB_PASS', 'password')}]`)}`],
    ['Klartext überschreibt envFrom', 'still a plain value', `${secret('DB_USER=bankadmin', 'DB_PASS=securePass123')}\n${bank(`[${host},{"name":"DB_USER","value":"bankadmin"},{"name":"DB_PASS","value":"securePass123"}]`, fromSecret)}`],
    ['falsches Passwort im Secret', "value is 'wrong'", `${secret('DB_USER=bankadmin', 'DB_PASS=wrong')}\n${bank(`[${host}]`, fromSecret)}`],
    ['Schlüssel ohne passenden Variablennamen', 'DB_USER is not set', `${secret('username=bankadmin', 'password=securePass123')}\n${bank(`[${host}]`, fromSecret)}`],
  ],
  'ConfigMap-as-Environment': [
    ['gemischt aus envFrom und configMapKeyRef', ok, `kubectl create cm app-config --from-literal=APP_MODE=production --from-literal=APP_VERSION=1.0 --from-literal=v=1.0\n${appEnv('envFrom: [{ configMapRef: { name: app-config } }], env: [{ name: APP_VERSION, valueFrom: { configMapKeyRef: { name: app-config, key: v } } }]')}`],
    ['Werte fest eingetragen', 'must come from ConfigMap', appEnv('env: [{ name: APP_MODE, value: production }, { name: APP_VERSION, value: "1.0" }]')],
  ],
  'ConfigMap-as-Files': [
    ['projected Volume, Pfad mit Schrägstrich', ok, `kubectl create cm html-config --from-literal=index.html='<h1>Welcome to Kubernetes</h1>' --from-literal=error.html='<h1>Error Page</h1>'\n${files('[{ name: v, mountPath: /usr/share/nginx/html/ }]', '[{ name: v, projected: { sources: [{ configMap: { name: html-config } }] } }]')}`],
    ['einzeln über subPath', ok, files('[{ name: v, mountPath: /usr/share/nginx/html/index.html, subPath: index.html }, { name: v, mountPath: /usr/share/nginx/html/error.html, subPath: error.html }]', '[{ name: v, configMap: { name: html-config } }]')],
    ['nur eine der Dateien', 'error.html must be mounted', files('[{ name: v, mountPath: /usr/share/nginx/html }]', '[{ name: v, configMap: { name: html-config, items: [{ key: index.html, path: index.html }] } }]')],
  ],
  'ConfigMap-Secret': [
    ['hartcodierte Werte', 'must come from ConfigMap', `{{0}}\n{{1}}\n${pod('apps', 'app-pod', '{ containers: [{ name: app, image: "busybox:1.36", command: [sleep, "9999"], env: [{ name: DATABASE_URL, value: "postgres://db.example.com:5432/production" }, { name: API_KEY, value: s3cr3t-ap1-k3y-f0r-pr0d }] }] }')}`],
  ],
  'Mount-ConfigMap': [
    ['projected Volume mit items', ok, `{{1}}\n${jsonPatch('apps', 'deploy app-workload', '[{"op":"replace","path":"/spec/template/spec/volumes","value":[{"name":"config","projected":{"sources":[{"configMap":{"name":"app-config","items":[{"key":"APP_MODE","path":"APP_MODE"},{"key":"APP_PORT","path":"APP_PORT"}]}}]}}]},{"op":"replace","path":"/spec/template/spec/containers/0/volumeMounts/0/mountPath","value":"/etc/appconfig/"}]')}\nkubectl -n apps rollout status deploy/app-workload --timeout=120s`],
  ],
  'Mount-TLS-Secret': [
    ['projected Volume', ok, `kubectl -n security create secret tls tls-secret --key ./task4.key --cert ./task4.crt\n${pod('security', 'secure-pod', '{ containers: [{ name: secure-pod, image: "redis:8.0.2", volumeMounts: [{ name: v, mountPath: /etc/tls/, readOnly: true }] }], volumes: [{ name: v, projected: { sources: [{ secret: { name: tls-secret } }] } }] }')}`],
  ],
  'cm-logs-verification': [
    ['Wert fest eingetragen', 'must come from ConfigMap', `kubectl -n olly create cm message-config --from-literal message='Hello, Kubernetes'\n${pod('olly', 'message-pod', `{ containers: [{ name: message-pod, image: "busybox:1.37.0", command: [sh, -c, 'while true; do echo "$MESSAGE"; sleep 5; done'], env: [{ name: MESSAGE, value: "Hello, Kubernetes" }] }] }`)}`],
  ],
  'CronJob-Challenge': [
    ['command und args getrennt, Strichpunkt', ok, challenge('0-59/5 * * * *', `image: "docker.io/library/busybox:latest", command: [sh, -c], args: ["echo 'Processing'; sleep 30"]`)],
    ['mehrzeilig, Minuten aufgezählt', ok, challenge('0,5,10,15,20,25,30,35,40,45,50,55 * * * *', `image: busybox, args: [/bin/sh, -c, "echo Processing\\nsleep 30\\n"]`)],
    ['ohne sleep', 'then sleep 30', challenge('*/5 * * * *', `image: busybox, command: [sh, -c, "echo Processing"]`)],
    ['ohne Shell', 'then sleep 30', challenge('*/5 * * * *', `image: busybox, command: [echo, "Processing && sleep 30"]`)],
    ['falscher Zeitplan', 'expected every 5 minutes', challenge('5 * * * *', `image: busybox, command: [sh, -c, "echo Processing && sleep 30"]`)],
  ],
  'cron-postgrep': [
    ['sh statt bash, mehrzeilig über args', ok, pg('00 3 * * *', `command: [sh, -c], args: ["echo Starting DB backup...\\nsleep 10\\necho Backup complete at $(date)"]`)],
    ['ohne Anführungszeichen zerfallenes Skript', 'The command must print', pg('0 3 * * *', `command: [/bin/bash, -c, echo, "Starting DB backup..."]`)],
    ['Datum beim Anlegen schon eingesetzt', 'Backup complete at <date>', pg('0 3 * * *', `command: [sh, -c, "echo Starting DB backup... && sleep 10 && echo Backup complete at Mon Jan 1"]`)],
  ],
  'cron-fin-backup': [
    ['args statt command', ok, fin(`args: [sh, -c, 'echo "$(date) Starting backup"']`)],
    ['ohne Datum', 'print the current date', fin(`command: [sh, -c, "echo Starting backup"]`)],
    ['bash gibt es in busybox nicht', 'does not exist in this image', fin(`command: [/bin/bash, -c, "date; echo Starting backup"]`)],
  ],
  'cronjob-data_Pipeline': [
    ['command und args, Strichpunkt', ok, pipeline(`command: [/bin/sh, -c], args: ["echo 'Running Data Job'; sleep 40"]`)],
    ['ohne sleep', 'then sleep 40', pipeline(`command: [sh, -c, "echo Running Data Job"]`)],
  ],
  'Canary-rollout': [
    ['8 + 2 statt 4 + 1', ok, canary(8, 2)],
    ['5 + 1 sind keine 20 %', '20% of the traffic', canary(5, 1)],
    ['falsches Canary-Image', 'Canary image', canary(4, 1, 'nginx:1.21')],
  ],
  'Blue-Green': [
    ['nur das Label color', ok, `${deploy('ios', 'web-app-green', 3, '{ color: green }', 'nginx:1.20')}\n${jsonPatch('ios', 'svc web-app-service', '[{"op":"replace","path":"/spec/selector","value":{"color":"green"}}]')}`],
    ['Service zeigt noch auf blue', "must be 'green'", jsonPatch('ios', 'svc web-app-service', '[{"op":"replace","path":"/spec/selector","value":{"app":"web-app","color":"blue"}}]')],
  ],
  'Run-Expose-Pod': [
    ['Service über ein anderes Label, benannter Port', ok, `f <<'E'\napiVersion: v1\nkind: Pod\nmetadata: { name: data-mining, namespace: ops, labels: { app: crypto-mining, x: a } }\nspec: { containers: [{ name: c, image: "docker.io/httpd:trixie", ports: [{ name: web, containerPort: 80 }] }] }\nE\nkubectl -n ops wait --for=condition=Ready pod/data-mining --timeout=90s\nf <<'E'\napiVersion: v1\nkind: Service\nmetadata: { name: data-mining, namespace: ops }\nspec: { selector: { x: a }, ports: [{ port: 80, targetPort: web }] }\nE`],
    ['falscher targetPort', 'must route to port 80', jsonPatch('ops', 'svc data-mining', '[{"op":"replace","path":"/spec/ports/0/targetPort","value":8080}]')],
    ['Selector trifft keinen Pod', 'no ready endpoints', jsonPatch('ops', 'svc data-mining', '[{"op":"replace","path":"/spec/selector","value":{"a":"b"}},{"op":"replace","path":"/spec/ports/0/targetPort","value":80}]')],
  ],
  'Scale-Web-Application-Service': [
    ['Selector role=webfrontend, benannter Port', ok, `{{2}}\n{{3}}\n${jsonPatch('ecommerce-platform', 'deploy ecommerce-frontend-deployment', '[{"op":"add","path":"/spec/template/spec/containers/0/ports/0/name","value":"http"}]')}\nkubectl -n ecommerce-platform rollout status deploy/ecommerce-frontend-deployment --timeout=120s\n${jsonPatch('ecommerce-platform', 'svc ecommerce-frontend-service', '[{"op":"replace","path":"/spec/selector","value":{"role":"webfrontend"}},{"op":"replace","path":"/spec/ports/0/targetPort","value":"http"}]')}`],
    ['falscher targetPort', 'must route to port 80', jsonPatch('ecommerce-platform', 'svc ecommerce-frontend-service', '[{"op":"replace","path":"/spec/ports/0/targetPort","value":8000}]')],
  ],
  'readiness-liveness': [
    ['benannter Port', ok, `{{2}}\n${jsonPatch('galaxy', 'deploy warp-core', '[{"op":"add","path":"/spec/template/spec/containers/0/ports","value":[{"name":"web","containerPort":80}]},{"op":"replace","path":"/spec/template/spec/containers/0/readinessProbe/httpGet/port","value":"web"},{"op":"replace","path":"/spec/template/spec/containers/0/livenessProbe/httpGet/port","value":"web"}]')}`],
  ],
  'init-container-one-piece': [
    ['weiteres emptyDir und Pfade mit Schrägstrich', ok, `{{0}}\n{{1}}\n{{2}}\n${jsonPatch('one-piece', 'deploy strawhat-deploy', '[{"op":"add","path":"/spec/template/spec/volumes/0","value":{"name":"tmp","emptyDir":{}}},{"op":"replace","path":"/spec/template/spec/initContainers/0/volumeMounts/1/mountPath","value":"/usr/share/nginx/html/"},{"op":"replace","path":"/spec/template/spec/containers/0/volumeMounts/0/mountPath","value":"/usr/share/nginx/html/"}]')}\nkubectl -n one-piece rollout status deploy/strawhat-deploy --timeout=120s`],
  ],
  'fix-deprecated-deployment': [
    ['Datei als JSON gespeichert', ok, 'cd /opt/course/api-fix && sed -i s#extensions/v1beta1#apps/v1# legacy-app.yaml && kubectl create --dry-run=client -f legacy-app.yaml -o json > x && mv x legacy-app.yaml && kubectl apply -f legacy-app.yaml'],
  ],
  'fix-deployment-with-quota': [
    ['nur Limits gesetzt (Requests folgen daraus)', ok, quota('{"limits":{"cpu":"190m","memory":"500Mi"}}')],
    ['andere passende Werte', ok, 'kubectl -n payments-prod scale deploy checkout-api --replicas=0; sleep 5\n' + quota('{"requests":{"cpu":"0.15","memory":"0.25Gi"},"limits":{"cpu":"0.25","memory":"512Mi"}}', ',{"op":"replace","path":"/spec/replicas","value":3}')],
    ['Quota wird überschritten', 'Not all 3', quota('{"requests":{"cpu":"300m","memory":"300Mi"},"limits":{"cpu":"500m","memory":"500Mi"}}')],
    ['Replicas reduziert', 'keep its 3 replicas', quota('{"requests":{"cpu":"100m","memory":"300Mi"},"limits":{"cpu":"200m","memory":"500Mi"}}', ',{"op":"replace","path":"/spec/replicas","value":1}')],
  ],
  'qos-scenario': [
    ['Skript mit jsonpath und printf', ok, `{{0}}\ncat > /opt/mars/qos-check.sh <<'E'\n#!/bin/bash\nprintf 'NAME QOS\\n'\nkubectl get po -n mars -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.qosClass}{"\\n"}{end}'\nE\nkubectl -n mars rollout status deploy/app-server`],
    ['Skript ohne QoS-Klasse', 'header with NAME and QOS', `echo 'kubectl get pods -n mars' > /opt/mars/qos-check.sh`],
  ],
  'joker-security-context': [
    ['runAsUser auf Pod-Ebene, Datei als JSON', ok, `cd /opt/course/20; kubectl create --dry-run=client -o json -f joker-deployment.yaml | jq '.spec.template.spec.securityContext={runAsUser:3000} | .spec.template.spec.containers[0].securityContext={allowPrivilegeEscalation:false,capabilities:{add:["NET_ADMIN","NET_RAW","NET_BIND_SERVICE"]}}' > joker-deployment-new.yaml; kubectl apply -f joker-deployment-new.yaml; kubectl -n joker rollout status deploy/joker-deployment --timeout=120s`],
    ['Container überschreibt den Pod-Wert', '3000', `cd /opt/course/20; jq '.spec.template.spec.containers[0].securityContext.runAsUser=1000' joker-deployment-new.yaml > x && mv x joker-deployment-new.yaml; kubectl apply -f joker-deployment-new.yaml; kubectl -n joker rollout status deploy/joker-deployment --timeout=120s`],
  ],
  'twin-pod-security': [
    ['eine UID vom Pod geerbt', ok, twin('{}', '{ runAsUser: 2000 }')],
    ['gleiche UID für beide', '', twin('{}', '{}')],
  ],
  'Namespaced-Pod-Viewer': [
    ['Verben auf mehrere Regeln verteilt', ok, `{{0}}\n${role('Role', 'dev-team-1', 'pod-reader-role', '[{ apiGroups: [""], resources: [pods], verbs: [get] }, { apiGroups: [""], resources: [pods], verbs: [list, watch] }]')}`],
    ['zusätzliches Schreibrecht', 'grants more', role('Role', 'dev-team-1', 'pod-reader-role', '[{ apiGroups: [""], resources: [pods], verbs: [get, list, watch, delete] }]')],
    ['Verb fehlt', 'missing: watch pods', role('Role', 'dev-team-1', 'pod-reader-role', '[{ apiGroups: [""], resources: [pods], verbs: [get, list] }]')],
  ],
  'Cluster-wide-Node-Reader': [
    ['watch zusätzlich, getrennte Regeln', ok, `{{0}}\n${role('ClusterRole', '', 'node-reader-crole', '[{ apiGroups: [""], resources: [nodes], verbs: [get] }, { apiGroups: [""], resources: [nodes], verbs: [list, watch] }]')}`],
    ['Schreibrecht', 'grants more', role('ClusterRole', '', 'node-reader-crole', '[{ apiGroups: [""], resources: [nodes], verbs: [get, list, update] }]')],
  ],
  'Cluster-wide-Read-pvc': [
    ['alles in einer Regel, zweites Subject', ok, `{{0}}\n${role('ClusterRole', '', 'storage-viewer-crole', '[{ apiGroups: ["", storage.k8s.io], resources: [persistentvolumeclaims, storageclasses], verbs: [watch, list, get] }]')}\n${jsonPatch('default', 'clusterrolebinding sara-storage-viewer-crbinding', '[{"op":"add","path":"/subjects/0","value":{"kind":"User","name":"x","apiGroup":"rbac.authorization.k8s.io"}}]')}`],
    ['falsche API-Gruppe', 'missing: ', role('ClusterRole', '', 'storage-viewer-crole', '[{ apiGroups: [""], resources: [persistentvolumeclaims, storageclasses], verbs: [watch, list, get] }]')],
  ],
  'Cross-namespace-Binding': [
    ['zu weites Recht', 'grants more', `{{0}}\n${role('Role', 'app-prod', 'log-reader-role', '[{ apiGroups: [""], resources: [pods, pods/log], verbs: [get] }]')}`],
  ],
  'RBAC-Fix': [
    ['zusätzliche Regel statt geänderter', ok, jsonPatch('project-alpha', 'role config-reader', '[{"op":"add","path":"/rules/0","value":{"apiGroups":[""],"resources":["configmaps"],"verbs":["get","list","watch"]}}]')],
  ],
  'RBAC-Manage-CronJobs': [
    ['Stern bei den Verben', ok, `{{0}}\n${role('Role', 'batch-processing', 'cronjob-lifecycle-role', '[{ apiGroups: [batch], resources: [cronjobs], verbs: ["*"] }]')}`],
    ['auch Rechte auf Pods', 'grants more', role('Role', 'batch-processing', 'cronjob-lifecycle-role', '[{ apiGroups: [batch, ""], resources: [cronjobs, pods], verbs: [get, list, watch, create, update, patch, delete] }]')],
  ],
  'RBAC-Secret': [
    ['alle Secrets lesbar', 'grants more', `{{0}}\n${role('Role', 'finance', 'single-secret-getter-role', '[{ apiGroups: [""], resources: [secrets], verbs: [get] }]')}`],
    ['anderes Secret', 'missing: get secrets api-key-v2', role('Role', 'finance', 'single-secret-getter-role', '[{ apiGroups: [""], resources: [secrets], verbs: [get], resourceNames: [other] }]')],
  ],
  'monkey.d.luffy-rbac': [
    ['Verben auf mehrere Regeln verteilt', ok, `{{0}}\n${role('Role', 'one-piece', 'strawhat-role', '[{ apiGroups: [apps], resources: [deployments], verbs: [get] }, { apiGroups: [apps], resources: [deployments], verbs: [list, watch] }]')}`],
  ],
  'Ingress-Path-Rewrite': [
    ['Regex mit Gruppe', ok, ing('legacy', 'legacy-ingress', `{ ingressClassName: nginx, rules: [${rule('legacy.example.com', path('/app(/|$)(.*)', 'legacy-svc', 'ImplementationSpecific'))}] }`, '{ nginx.ingress.kubernetes.io/rewrite-target: "/$2", nginx.ingress.kubernetes.io/use-regex: "true" }')],
    ['Umschreibung auf falschen Pfad', "sends '/app'", ing('legacy', 'legacy-ingress', `{ rules: [${rule('legacy.example.com', path('/app', 'legacy-svc'))}] }`, '{ nginx.ingress.kubernetes.io/rewrite-target: "/app" }')],
  ],
  'Ingress-Route-api-video': [
    ['zwei Regeln für denselben Host', ok, `${ing('streaming', 'app-ingress', `{ ingressClassName: traefik, rules: [${rule('streams.local', path('/video', 'video-service'))}, ${rule('streams.local', path('/api', 'api-service'))}] }`)}\n{{2}}`],
    ['Services vertauscht', 'must route to', ing('streaming', 'app-ingress', `{ ingressClassName: traefik, rules: [${rule('streams.local', path('/api', 'video-service'), path('/video', 'api-service'))}] }`)],
  ],
  'Ingress-with-Default-Backend': [
    ['weitere Regel davor', ok, ing('main', 'site-ingress', `{ ingressClassName: nginx, defaultBackend: { service: { name: error-page-svc, port: { number: 80 } } }, rules: [${rule('other.example.com', path('/', 'main-site-svc'))}, ${rule('main.example.com', path('/', 'main-site-svc'))}] }`, '{ nginx.ingress.kubernetes.io/rewrite-target: / }')],
    ['ohne defaultBackend', 'defaultBackend service must be', ing('main', 'site-ingress', `{ ingressClassName: nginx, rules: [${rule('main.example.com', path('/', 'main-site-svc'))}] }`, '{ nginx.ingress.kubernetes.io/rewrite-target: / }')],
  ],
  'tls-ingress': [
    ['zwei Regeln und zusätzlicher TLS-Eintrag', ok, ing('class-1a', 'hero-reg-ingress', `{ ingressClassName: nginx, tls: [{ hosts: [x.example.com], secretName: ua-heroes-tls }, { hosts: [heroes.ua-academy.com], secretName: ua-heroes-tls }], rules: [${rule('heroes.ua-academy.com', path('/verify', 'verify-service'))}, ${rule('heroes.ua-academy.com', path('/register', 'register-service'))}] }`)],
    ['Pfad fehlt', '/verify must route', ing('class-1a', 'hero-reg-ingress', `{ ingressClassName: nginx, tls: [{ hosts: [heroes.ua-academy.com], secretName: ua-heroes-tls }], rules: [${rule('heroes.ua-academy.com', path('/register', 'register-service'))}] }`)],
  ],
  'NetworkPolicy-Allow-backend': [
    ['matchExpressions, Protokoll weggelassen', ok, backend('[{ from: [{ podSelector: { matchExpressions: [{ key: role, operator: In, values: [frontend] }] } }], ports: [{ port: 80 }] }]')],
    ['alle Pods erlaubt', 'Only Pods labeled role=frontend', backend('[{ ports: [{ port: 80 }] }]')],
    ['alle Ports erlaubt', 'Only TCP port 80', backend(`[{ from: [{ ${label('role', 'frontend')} }] }]`)],
    ['Egress ebenfalls gesperrt', 'egress must stay unrestricted', backend(`[{ from: [{ ${label('role', 'frontend')} }], ports: [{ port: 80 }] }]`, '[Ingress, Egress]')],
  ],
  'NetworkPolicy-Ingress': [
    ['eigener Namespace über namespaceSelector', ok, np('netpol-demo6', 'internal-only', `{ podSelector: {}, ingress: [{ from: [{ ${nsIs('netpol-demo6')} }] }] }`)],
    ['alle Namespaces erlaubt', 'other namespaces must be denied', np('netpol-demo6', 'internal-only', '{ podSelector: {}, policyTypes: [Ingress], ingress: [{ from: [{ namespaceSelector: {} }] }] }')],
  ],
  'NetworkPolicy-DNS': [
    ['nur zum Cluster-DNS', ok, dns(`[{ to: [{ ${nsIs('kube-system')}, ${label('k8s-app', 'kube-dns')} }], ports: [{ port: 53, protocol: UDP }] }]`)],
    ['Ingress nicht gesperrt', 'incoming traffic must be blocked', dns('[{ ports: [{ port: 53, protocol: UDP }] }]', '[Egress]')],
    ['TCP statt UDP', 'UDP/53 to the cluster DNS must be allowed', dns('[{ ports: [{ port: 53 }] }]')],
    ['alle ausgehenden Ports offen', 'other than UDP/53 must be blocked', dns('[{}]')],
  ],
  'NetworkPolicy-Network': [
    ['eine matchExpression für beide Apps', ok, redis('[{ podSelector: { matchExpressions: [{ key: app, operator: In, values: [app1, app2] }] } }]')],
    ['app2 fehlt', 'app=app2 must be allowed', redis(`[{ ${label('app', 'app1')} }]`)],
    ['alle Pods erlaubt', 'Other Pods', redis('[{ podSelector: {} }]')],
  ],
  'NetworkPolicy-Cross-Namespace': [
    ['matchExpressions, Protokoll weggelassen', ok, cross(`[{ namespaceSelector: { matchExpressions: [{ key: kubernetes.io/metadata.name, operator: In, values: [external-ns] }] }, ${label('app', 'target')} }]`)],
    ['ODER statt UND', "in the same 'to' entry", cross(`[{ ${nsIs('external-ns')} }, { ${label('app', 'target')} }]`)],
  ],
  'network-port': [
    ['Reihenfolge vertauscht, matchExpressions', ok, multi(`[{ from: [{ ${label('role', 'admin')} }], ports: [{ port: 443 }] }, { from: [{ ${label('role', 'frontend')} }], ports: [{ port: 80 }] }]`)],
    ['beide dürfen beides', 'is only for role=', multi(`[{ from: [{ ${label('role', 'admin')} }, { ${label('role', 'frontend')} }], ports: [{ port: 443 }, { port: 80 }] }]`)],
  ],
};
