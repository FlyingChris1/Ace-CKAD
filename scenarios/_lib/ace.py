#!/usr/bin/env python3
"""Hilfen für die verify.sh-Skripte: vergleicht Ergebnisse statt Schreibweisen.

REF ist TYP/NAME (z. B. deploy/web oder pod/app) oder file:PFAD für ein Manifest.
Die Befehle stehen unten bei den Funktionen cmd_*.
"""
import base64
import ipaddress
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile


def kube(*args):
    p = subprocess.run(['kubectl', *args], capture_output=True, text=True)
    return p.stdout if p.returncode == 0 else None


def get(ns, *ref):
    out = kube(*(['-n', ns] if ns and ns != '-' else []), 'get', *ref, '-o', 'json')
    return json.loads(out) if out else None


def load_docs(path):
    import yaml
    with open(path, encoding='utf-8') as f:
        docs = [d for d in yaml.safe_load_all(f) if d]
    return [i for d in docs for i in (d.get('items') or [] if d.get('kind') == 'List' else [d])]


def workload(ns, ref):
    if ref.startswith('file:'):
        docs = [d for d in load_docs(ref[5:]) if pod_spec(d)]
        return docs[0] if docs else None
    return get(ns, ref)


def pod_spec(obj):
    spec = (obj or {}).get('spec') or {}
    if obj and obj.get('kind') == 'CronJob':
        spec = (spec.get('jobTemplate') or {}).get('spec') or {}
    if obj and obj.get('kind') != 'Pod':
        spec = (spec.get('template') or {}).get('spec') or {}
    return spec


def container(spec, name='-'):
    for c in spec.get('containers') or []:
        if name in ('-', c['name']):
            return c
    return None


# ------------------------------------------------------------ Umgebungsvariablen
class Sources:
    def __init__(self, ns):
        self.ns, self.cache = ns, {}

    def data(self, kind, name):
        if (kind, name) not in self.cache:
            obj = get(self.ns, kind, name) or {}
            data = dict(obj.get('data') or {})
            if kind == 'secret':
                data = {k: base64.b64decode(v).decode('utf-8', 'replace') for k, v in data.items()}
            else:
                data.update({k: base64.b64decode(v).decode('utf-8', 'replace') for k, v in (obj.get('binaryData') or {}).items()})
            self.cache[kind, name] = data
        return self.cache[kind, name]


def expand(text, env):
    """$(NAME) wie im Kubelet: unbekannte Namen bleiben stehen, $$ wird zu $."""
    return re.sub(r'\$\$|\$\(([\w.-]+)\)', lambda m: '$' if m[0] == '$$' else env.get(m[1], (m[0],))[0], text)


def effective_env(ns, c):
    """Name -> (Wert, Herkunft). envFrom zuerst, env überschreibt."""
    src, env = Sources(ns), {}
    for e in c.get('envFrom') or []:
        for field, kind in (('configMapRef', 'configmap'), ('secretRef', 'secret')):
            if e.get(field):
                name = e[field]['name']
                for k, v in src.data(kind, name).items():
                    env[e.get('prefix', '') + k] = (v, f'{kind}/{name}:{k}')
    for e in c.get('env') or []:
        vf = e.get('valueFrom') or {}
        for field, kind in (('configMapKeyRef', 'configmap'), ('secretKeyRef', 'secret')):
            if vf.get(field):
                name, key = vf[field]['name'], vf[field]['key']
                data = src.data(kind, name)
                if key in data:
                    env[e['name']] = (data[key], f'{kind}/{name}:{key}')
                else:
                    env.pop(e['name'], None)
        if not vf:
            value = e.get('value', '')
            only = re.fullmatch(r'\$\(([\w.-]+)\)', value)
            origin = env[only[1]][1] if only and only[1] in env else 'plain'
            env[e['name']] = (expand(value, env), origin)
    return env


def cmd_env(ns, ref, var, name='-'):
    """env NS REF VARIABLE [CONTAINER] -> Herkunft (configmap/NAME:KEY, secret/NAME:KEY, plain), dann Wert"""
    c = container(pod_spec(workload(ns, ref)), name)
    found = effective_env(ns, c).get(var) if c else None
    if not found:
        return 1
    print(found[1])
    print(found[0].replace('\n', '\\n'))  # ein versehentliches Zeilenende sichtbar machen
    return 0


# ------------------------------------------------------------ Dateien aus Volumes
norm = lambda p: '/' + '/'.join(x for x in p.split('/') if x and x != '.')


def cmd_file(ns, ref, path, name='-'):
    """file NS REF PFAD [CONTAINER] -> Herkunft der Datei im Container (configmap/NAME:KEY oder secret/NAME:KEY)"""
    spec = pod_spec(workload(ns, ref))
    c = container(spec, name)
    if not c:
        return 1
    path, src = norm(path), Sources(ns)
    mounts = [m for m in c.get('volumeMounts') or [] if (path + '/').startswith(norm(m['mountPath']).rstrip('/') + '/')]
    if not mounts:
        return 1
    m = max(mounts, key=lambda m: len(norm(m['mountPath'])))
    rel = (norm(m.get('subPath', '')) + '/' + path[len(norm(m['mountPath']).rstrip('/')):]).strip('/')
    rel = '/'.join(x for x in rel.split('/') if x)
    vol = next((v for v in spec.get('volumes') or [] if v['name'] == m['name']), {})
    parts = (vol.get('projected') or {}).get('sources') or [vol]
    for p in parts:
        for kind, field in (('configmap', 'configMap'), ('secret', 'secret')):
            s = p.get(field)
            if not s:
                continue
            obj = s.get('name') or s.get('secretName')
            files = {i['path'].strip('/'): i['key'] for i in s['items']} if s.get('items') else {k: k for k in src.data(kind, obj)}
            if rel in files and files[rel] in src.data(kind, obj):
                print(f'{kind}/{obj}:{files[rel]}')
                return 0
    return 1


def cmd_mount(ns, ref, path, name='-'):
    """mount NS REF PFAD [CONTAINER|init:CONTAINER] -> Name des Volumes, das genau dort eingehängt ist"""
    spec = pod_spec(workload(ns, ref))
    if name.startswith('init:'):
        c = next((c for c in spec.get('initContainers') or [] if c['name'] == name[5:]), None)
    else:
        c = container(spec, name)
    for m in (c or {}).get('volumeMounts') or []:
        if norm(m['mountPath']) == norm(path):
            print(m['name'])
            return 0
    return 1


# ------------------------------------------------------------ Images und Zeitpläne
def norm_image(ref):
    ref, _, digest = ref.partition('@')
    first, _, rest = ref.partition('/')
    if not rest or not re.search(r'[.:]|^localhost$', first):
        ref = 'docker.io/' + (ref if rest else 'library/' + ref)
    elif first in ('docker.io', 'index.docker.io'):
        ref = 'docker.io/' + (rest if '/' in rest else 'library/' + rest)
    if ':' not in ref.rsplit('/', 1)[1] and not digest:
        ref += ':latest'
    return ref + ('@' + digest if digest else '')


def cmd_image(found, expected):
    """image GEFUNDEN ERWARTET -> gleich? (busybox = docker.io/library/busybox:latest)"""
    return 0 if found and norm_image(found) == norm_image(expected) else 1


def cron_fields(expr):
    names = {'@yearly': '0 0 1 1 *', '@annually': '0 0 1 1 *', '@monthly': '0 0 1 * *', '@weekly': '0 0 * * 0',
             '@daily': '0 0 * * *', '@midnight': '0 0 * * *', '@hourly': '0 * * * *'}
    parts = names.get(expr.strip(), expr).split()
    if len(parts) != 5:
        raise ValueError(expr)
    months = 'jan feb mar apr may jun jul aug sep oct nov dec'.split()
    days = 'sun mon tue wed thu fri sat'.split()
    result = []
    for text, (lo, hi), words, base in zip(parts, ((0, 59), (0, 23), (1, 31), (1, 12), (0, 6)), ((), (), (), months, days), (0, 0, 0, 1, 0)):
        num = lambda s: words.index(s.lower()) + base if s.lower() in words else int(s)
        values = set()
        for item in text.split(','):
            rng, _, step = item.partition('/')
            if rng in ('*', '?'):
                a, b = lo, hi
            elif '-' in rng:
                a, b = map(num, rng.split('-'))
            else:
                a = num(rng)
                b = hi if step else a
            values |= set(range(a, b + 1, int(step or 1)))
        result.append(frozenset(values))
    return result


def cmd_cron(found, expected):
    """cron GEFUNDEN ERWARTET -> gleiche Startzeiten?"""
    try:
        return 0 if cron_fields(found) == cron_fields(expected) else 1
    except ValueError:
        return 1


# ------------------------------------------------------------ Was tut der Container-Befehl?
def cmd_trace(ns, ref, shells='sh,ash'):
    """trace NS REF [SHELLS] -> führt command+args mit Attrappen für sleep und date aus und druckt die Ausgabe.

    So zählt, was der Befehl tut, nicht wie er aufgeteilt oder zitiert ist."""
    c = container(pod_spec(workload(ns, ref)))
    argv = (c.get('command') or []) + (c.get('args') or []) if c else []
    if not argv:
        print('(no command)')
        return 1
    env = effective_env(ns, c)
    argv = [expand(a, env) for a in argv]
    shell = os.path.basename(argv[0])
    if shell in ('sh', 'ash', 'bash') and shell not in shells.split(','):
        print(f"('{argv[0]}' does not exist in this image)")
        return 1
    if shell in ('sh', 'ash'):
        argv[0] = 'bash'
    tmp = tempfile.mkdtemp()
    try:
        os.chmod(tmp, 0o755)
        for name, body in (('sleep', 'echo "SLEEP ${1%s}"'), ('date', 'echo DATE')):
            with open(f'{tmp}/{name}', 'w') as f:
                f.write(f'#!/bin/bash\n{body}\n')
            os.chmod(f'{tmp}/{name}', 0o755)
        p = subprocess.Popen(argv, cwd='/', user=65534, group=65534, extra_groups=[], start_new_session=True, text=True,
                             env={**{k: v[0] for k, v in env.items()}, 'PATH': f'{tmp}:/usr/bin:/bin', 'HOME': '/'},
                             stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, errors='replace')
        try:
            out, _ = p.communicate(timeout=5)
        except subprocess.TimeoutExpired:
            os.killpg(p.pid, signal.SIGKILL)
            out = (p.communicate()[0] or '')[:2000] + '\n(does not terminate)'
    except OSError as e:
        out = f'(cannot run: {e.strerror}: {argv[0]})'
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print('\n'.join(' '.join(l.split()) for l in out.splitlines() if l.strip()))
    return 0


# ------------------------------------------------------------ SecurityContext
def cmd_sec(ns, ref, field, name='-'):
    """sec NS REF FELD [CONTAINER] -> wirksamer Wert: Container-Ebene vor Pod-Ebene"""
    spec = pod_spec(workload(ns, ref))
    c = container(spec, name)
    if not c:
        return 1
    for level in (c.get('securityContext') or {}, spec.get('securityContext') or {}):
        value = level
        for key in field.split('.'):
            value = value.get(key) if isinstance(value, dict) else None
        if value is not None:
            print(' '.join(map(str, value)) if isinstance(value, list) else json.dumps(value).strip('"'))
            return 0
    return 1


# ------------------------------------------------------------ RBAC
def cmd_rbac(ns, role, *args):
    """rbac NS|- ROLLE BEDARF... [only [ZUSÄTZLICH_ERLAUBT...]]    BEDARF: gruppe/ressource:verb,verb[@name]

    Prüft, was die Regeln zusammen erlauben. Mit only darf die Rolle nichts darüber hinaus gewähren."""
    obj = get(ns, 'clusterrole' if ns == '-' else 'role', role) or {}
    rules = [r for r in obj.get('rules') or [] if r.get('resources')]
    strict = 'only' in args
    split = args.index('only') if strict else len(args)

    def parse(items):
        out = set()
        for item in items:
            target, verbs = item.split(':')
            verbs, _, name = verbs.partition('@')
            group, _, resource = target.partition('/')
            out |= {('' if group == 'core' else group, resource, v, name) for v in verbs.split(',')}
        return out

    need, extra = parse(args[:split]), parse(args[split + 1:])
    show = lambda g, r, v, n: f"{v} {r}{'.' + g if g else ''}{' ' + n if n else ''}"
    has = lambda r, field, value: value in (r.get(field) or []) or '*' in (r.get(field) or [])
    missing = [show(*n) for n in sorted(need) if not any(
        has(r, 'apiGroups', n[0]) and has(r, 'resources', n[1]) and has(r, 'verbs', n[2])
        and (not r.get('resourceNames') or n[3] in r['resourceNames']) for r in rules)]
    if missing:
        print('missing: ' + ', '.join(missing))
        return 1
    if strict:
        real = set((kube('api-resources', '-o', 'name') or '').split())
        allowed, too_much = need | extra, set()
        for r in rules:
            for g in r.get('apiGroups') or []:
                for res in r['resources']:
                    base = res.split('/')[0]
                    # Kombinationen, die es gar nicht gibt, gewähren nichts.
                    if '*' not in (g, base) and (f'{base}.{g}' if g else base) not in real:
                        continue
                    for v in r['verbs']:
                        for n in r.get('resourceNames') or ['']:
                            if (g, res, v, n) not in allowed and (g, res, v, '') not in allowed:
                                too_much.add(show(g, res, v, n))
        too_much = sorted(too_much)
        if too_much:
            print('grants more than asked for: ' + ', '.join(too_much))
            return 1
    return 0


# ------------------------------------------------------------ Services und Ingress
def cmd_backends(ns, svc):
    """backends NS SERVICE -> je bereitem Endpunkt eine Zeile: POD PORT"""
    items = (get(ns, 'endpointslices', '-l', f'kubernetes.io/service-name={svc}') or {}).get('items') or []
    lines = {f"{e['targetRef']['name']} {p.get('port')}" for s in items for e in s.get('endpoints') or []
             if e.get('targetRef') and (e.get('conditions') or {}).get('ready', True) for p in s.get('ports') or []}
    if not lines:
        return 1
    print('\n'.join(sorted(lines)))
    return 0


def cmd_pods(ns, ref):
    """pods NS REF -> Namen der Pods des Workloads, ohne gerade endende"""
    obj = get(ns, ref)
    if not obj:
        return 1
    labels = obj['spec']['selector']['matchLabels']
    items = (get(ns, 'pods', '-l', ','.join(f'{k}={v}' for k, v in labels.items())) or {}).get('items') or []
    owners = {r['metadata']['name'] for r in (get(ns, 'rs') or {}).get('items') or []
              if any(o['uid'] == obj['metadata']['uid'] for o in r['metadata'].get('ownerReferences') or [])}
    for p in items:
        if not p['metadata'].get('deletionTimestamp') and any(o['name'] in owners for o in p['metadata'].get('ownerReferences') or []):
            print(p['metadata']['name'])
    return 0


def cmd_route(ns, name, host, path):
    """route NS INGRESS HOST PFAD -> SERVICE:PORT PATHTYPE REGELPFAD ZIELPFAD (nach rewrite-target)

    Egal, ob mehrere Regeln denselben Host haben und ob der Port per Nummer oder Name angegeben ist."""
    ing = get(ns, 'ingress', name)
    if not ing:
        return 1
    ann = ing['metadata'].get('annotations') or {}
    rewrite = ann.get('nginx.ingress.kubernetes.io/rewrite-target')
    hits = []
    for rule in ing['spec'].get('rules') or []:
        if rule.get('host') != host:
            continue
        for p in (rule.get('http') or {}).get('paths') or []:
            pat, kind, match = p.get('path') or '/', p['pathType'], None
            if kind != 'Exact' and (path + '/').startswith(pat.rstrip('/') + '/') or pat == path:
                match = re.match('', path)
            if rewrite and re.search(r'[(\[*$|]', pat):
                try:
                    match = re.match(pat, path, re.I)
                except re.error:
                    pass
            if match:
                hits.append((kind == 'Exact', len(pat), p, match))
    if not hits:
        return 1
    _, _, p, match = max(hits, key=lambda h: h[:2])
    svc = p['backend'].get('service') or {}
    port = svc.get('port') or {}
    number = port.get('number')
    if not number:
        ports = ((get(ns, 'svc', svc.get('name', '-')) or {}).get('spec') or {}).get('ports') or []
        number = next((x['port'] for x in ports if x.get('name') == port.get('name')), '?')
    target = path
    if rewrite:
        groups = (None,) + match.groups()
        target = re.sub(r'\$(\d)', lambda m: (groups[int(m[1])] or '') if int(m[1]) < len(groups) else '', rewrite) or '/'
    print(f"{svc.get('name')}:{number} {p['pathType']} {p.get('path') or '/'} {target}")
    return 0


# ------------------------------------------------------------ NetworkPolicy
def selects(selector, labels):
    if any(labels.get(k) != v for k, v in (selector.get('matchLabels') or {}).items()):
        return False
    for e in selector.get('matchExpressions') or []:
        k, op, values = e['key'], e['operator'], e.get('values') or []
        if not {'In': labels.get(k) in values, 'NotIn': labels.get(k) not in values,
                'Exists': k in labels, 'DoesNotExist': k not in labels}[op]:
            return False
    return True


def cmd_netpol(ns, name):
    """netpol NS NAME < Fälle. Wertet die Policy für gedachte Verbindungen aus, eine pro Zeile:

      +|- in|out ZIEL_LABELS NAMESPACE/PEER_LABELS PROTO/PORT # Meldung     (+ muss erlaubt sein, - verboten)
      +|- sel LABELS # Meldung                                             (wählt die Policy diesen Pod aus?)
    Labels: a=b,c=d oder _ für keine. Namespace . ist der eigene, ein unbekannter gilt als fremder Namespace."""
    policy = get(ns, 'networkpolicy', name)
    if not policy:
        print(f"NetworkPolicy '{name}' not found")
        return 1
    spec = policy['spec']
    labels = lambda s: {} if s == '_' else dict(x.split('=', 1) for x in s.split(','))
    ns_labels = {n['metadata']['name']: n['metadata'].get('labels') or {} for n in get('-', 'namespaces')['items']}
    named = {}
    for p in (get(ns, 'pods') or {}).get('items') or []:
        for c in p['spec']['containers']:
            for port in c.get('ports') or []:
                if port.get('name'):
                    named.setdefault((port['name'], port.get('protocol', 'TCP')), port['containerPort'])

    def peer_ok(peer, peer_ns, peer_labels):
        if 'ipBlock' in peer:
            ip = ipaddress.ip_address('10.42.250.250')
            block = peer['ipBlock']
            return ip in ipaddress.ip_network(block['cidr'], False) and not any(ip in ipaddress.ip_network(x, False) for x in block.get('except') or [])
        if peer.get('namespaceSelector') is not None:
            if not selects(peer['namespaceSelector'], ns_labels.get(peer_ns, {'kubernetes.io/metadata.name': peer_ns})):
                return False
        elif peer_ns != ns:
            return False
        return selects(peer.get('podSelector') or {}, peer_labels)

    def port_ok(rule, proto, number):
        ports = rule.get('ports') or []
        for p in ports:
            if p.get('protocol', 'TCP') != proto:
                continue
            port = p.get('port')
            if isinstance(port, str) and not port.isdigit():
                port = named.get((port, proto))
            if port is None and 'port' not in p or port is not None and int(port) <= number <= int(p.get('endPort', port)):
                return True
        return not ports

    def allowed(direction, target, peer_ns, peer_labels, proto, number):
        kind, field, side = ('Ingress', 'ingress', 'from') if direction == 'in' else ('Egress', 'egress', 'to')
        if not selects(spec.get('podSelector') or {}, target) or kind not in (spec.get('policyTypes') or []):
            return True  # von dieser Policy nicht eingeschränkt
        return any(port_ok(r, proto, number) and (not r.get(side) or any(peer_ok(p, peer_ns, peer_labels) for p in r[side]))
                   for r in spec.get(field) or [])

    ok = True
    for line in sys.stdin:
        case, _, message = line.partition('#')
        f = case.split()
        if not f:
            continue
        if f[1] == 'sel':
            result = selects(spec.get('podSelector') or {}, labels(f[2]))
        else:
            peer_ns, _, peer = f[3].partition('/')
            proto, _, number = f[4].partition('/')
            result = allowed(f[1], labels(f[2]), ns if peer_ns == '.' else peer_ns, labels(peer), proto, int(number))
        if result != (f[0] == '+'):
            ok = False
            print('❌ ' + message.strip())
    return 0 if ok else 1


# ------------------------------------------------------------ Manifeste
def cmd_manifest(path, kind, name):
    """manifest PFAD KIND NAME -> das Objekt aus der YAML/JSON-Datei als JSON"""
    try:
        docs = load_docs(path)
    except Exception as e:  # ungültiges YAML
        print(f'invalid YAML: {str(e).splitlines()[0]}', file=sys.stderr)
        return 1
    for d in docs:
        if d.get('kind') == kind and (d.get('metadata') or {}).get('name') == name:
            print(json.dumps(d))
            return 0
    return 1


if __name__ == '__main__':
    command = globals().get('cmd_' + (sys.argv[1] if len(sys.argv) > 1 else ''))
    if not command:
        sys.exit('Unbekannter Befehl. ' + __doc__)
    sys.exit(command(*sys.argv[2:]))
