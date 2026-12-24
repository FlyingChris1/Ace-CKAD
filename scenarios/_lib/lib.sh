# Gemeinsame Hilfen der verify.sh-Skripte. Details stehen in ace.py.
ace(){ python3 /usr/local/lib/ace/scenarios/_lib/ace.py "$@"; }
# Herkunft und Wert einer Umgebungsvariable, egal ob über env, envFrom oder ein Präfix gesetzt.
env_source(){ ace env "$@" 2>/dev/null | head -n1; }
env_value(){ ace env "$@" 2>/dev/null | tail -n +2; }
