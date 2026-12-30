#!/bin/bash
# Prova do envs_do_phpunit (wt-lib.sh): as <env>/<server> do phpunit.xml que o wt-setup.sh passa ao migrate do banco de teste.
# Uso: bash tests/phpunit-env.sh   (precisa de php com simplexml no PATH)
raiz=$(cd "$(dirname "$0")/.." && pwd)
. "$raiz/skills/worktree-orca/wt-lib.sh"
command -v php >/dev/null || { echo "sem php no PATH: pulado"; exit 0; }
# Dentro do repositório: o php em contêiner não enxerga o /tmp.
d=$(mktemp -d "$raiz/tests/.phpunit-env.XXXXXX")
trap 'rm -rf "$d"' EXIT
falhas=0
ok() { echo "ok   $1"; }
ruim() { echo "FALHA $1"; falhas=$((falhas + 1)); }

printf '%s\r\n' '<phpunit>' '<php>' \
    '<env name="APP_ENV" value="testing"/>' \
    '<env force="true" name="AUDITORIA_TRIGGERS_APOS_MIGRATE" value="false"/>' \
    "<server name='BCRYPT_ROUNDS' value='4'/>" \
    '<env name="MAIL_FROM_NAME" value="A &amp; B com espaço"/><env name="DUAS_NA_LINHA" value="1"/>' \
    '<env name="DB_DATABASE" value=":memory:"/>' \
    '<env name="DATABASE_URL" value="mysql://root@127.0.0.1/principal_test"/>' \
    '<env name="TENANCY_DB_PREFIX" value="principal_test_tenant_"/>' \
    '<env name="REDIS_PREFIX" value="principal_"/>' \
    '<env name="CACHE_PREFIX" value="principal_"/>' \
    '<env name="app.key" value="nome inválido"/>' \
    '<!-- <env name="COMENTADA" value="x"/>' \
    '     <env name="COMENTADA_2" value="y"/> -->' \
    '</php>' '</phpunit>' > "$d/phpunit.xml"
esperado=$'APP_ENV=testing\nAUDITORIA_TRIGGERS_APOS_MIGRATE=false\nBCRYPT_ROUNDS=4\nMAIL_FROM_NAME=A & B com espaço\nDUAS_NA_LINHA=1'
veio=$(envs_do_phpunit "$d")
if [ "$veio" = "$esperado" ]; then ok "env e server, qualquer ordem e aspas, entidades; sem banco, prefixos, nome inválido nem comentário"
else ruim "veio: $veio"; fi

( set -euo pipefail; while IFS= read -r l; do export "$l"; done < <(envs_do_phpunit "$d") ) \
    && ok "toda linha é exportável sob set -eu" || ruim "export derrubou"

mkdir -p "$d/bin"; printf '#!/bin/bash\necho "$*" > "%s/chamado"\nexec php "$@"\n' "$d" > "$d/bin/php-do-container"; chmod +x "$d/bin/php-do-container"
veio=$(envs_do_phpunit "$d" "$d/bin/php-do-container")
[ "$veio" = "$esperado" ] && [ -s "$d/chamado" ] && ok "usa o php indicado (DDEV: ddev exec --raw php)" || ruim "php indicado: $veio"

mv "$d/phpunit.xml" "$d/phpunit.xml.dist"
[ -n "$(envs_do_phpunit "$d")" ] && ok "cai para o phpunit.xml.dist" || ruim "não leu o .dist"

printf '<phpunit><php>' > "$d/phpunit.xml"
veio=$(envs_do_phpunit "$d"; echo "status=$?")
[ "$veio" = "status=0" ] && ok "XML quebrado: vazio e status 0" || ruim "XML quebrado: $veio"

rm "$d/phpunit.xml" "$d/phpunit.xml.dist"
veio=$(envs_do_phpunit "$d"; echo "status=$?")
[ "$veio" = "status=0" ] && ok "sem phpunit: vazio e status 0" || ruim "sem phpunit: $veio"

printf '<phpunit><php><env name="A" value="1"/></php></phpunit>' > "$d/phpunit.xml"
veio=$(envs_do_phpunit "$d" "$d/sem-php" 2>&1; echo "status=$?")
[ "$veio" = "status=0" ] && ok "sem php: vazio e status 0" || ruim "sem php: $veio"

[ $falhas = 0 ] && echo "TUDO OK" || { echo "$falhas falha(s)"; exit 1; }
