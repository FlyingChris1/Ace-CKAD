# Wird über BASH_ENV vor verify.sh geladen und merkt sich den zuletzt fehlgeschlagenen Befehl.
unset BASH_ENV
trap 'echo "ACE_ERR $LINENO ${BASH_COMMAND%%$'"'"'\n'"'"'*}" >&2' ERR
