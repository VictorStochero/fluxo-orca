#!/bin/bash
# Prova do envs_do_phpunit (wt-lib.sh): as <env> do phpunit.xml que o wt-setup.sh passa ao migrate do banco de teste.
# Uso: bash tests/phpunit-env.sh
raiz=$(cd "$(dirname "$0")/.." && pwd)
. "$raiz/skills/worktree-orca/wt-lib.sh"
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
falhas=0
ok() { echo "ok   $1"; }
ruim() { echo "FALHA $1"; falhas=$((falhas + 1)); }

printf '%s\r\n' '<phpunit>' '<php>' \
    '<env name="APP_ENV" value="testing"/>' \
    '<env name="AUDITORIA_TRIGGERS_APOS_MIGRATE" value="false" force="true"/>' \
    '<env name="MAIL_FROM_NAME" value="Teste com espaço"/>' \
    '<env name="DB_DATABASE" value=":memory:"/>' \
    '<!-- <env name="DB_CONNECTION" value="sqlite"/> -->' \
    '<!-- <env name="COMENTADA" value="x"/> -->' \
    '</php>' '</phpunit>' > "$d/phpunit.xml"
esperado=$'APP_ENV=testing\nAUDITORIA_TRIGGERS_APOS_MIGRATE=false\nMAIL_FROM_NAME=Teste com espaço'
veio=$(envs_do_phpunit "$d")
if [ "$veio" = "$esperado" ]; then ok "lê as <env>, sem DB_*, sem comentadas e sem CR"; else ruim "veio: $veio"; fi

mv "$d/phpunit.xml" "$d/phpunit.xml.dist"
[ -n "$(envs_do_phpunit "$d")" ] && ok "cai para o phpunit.xml.dist" || ruim "não leu o .dist"

rm "$d/phpunit.xml.dist"
veio=$(envs_do_phpunit "$d"; echo "status=$?")
[ "$veio" = "status=0" ] && ok "sem phpunit: vazio e status 0" || ruim "sem phpunit: $veio"

( set -euo pipefail; printf '<php></php>\n' > "$d/phpunit.xml"; envs=(); while IFS= read -r l; do envs+=("$l"); done < <(envs_do_phpunit "$d"); for e in ${envs[@]+"${envs[@]}"}; do export "$e"; done ) \
    && ok "phpunit sem <env> não derruba o setup (set -eu, lista vazia)" || ruim "lista vazia derrubou"

[ $falhas = 0 ] && echo "TUDO OK" || { echo "$falhas falha(s)"; exit 1; }
