#!/usr/bin/env bash
# Integração do setup/archive com Flock falso, sem serviços reais.
raiz=$(cd "$(dirname "$0")/.." && pwd)
temporario=$(mktemp -d "$raiz/tests/.wt-flock.XXXXXX")
if command -v cygpath >/dev/null 2>&1; then temporario=$(cygpath -u "$temporario"); fi
export HOME="$temporario/home"
export TMPDIR="$temporario"
mkdir -p "$HOME" "$temporario/bin"
trap 'rm -rf "$temporario"' EXIT
falhas=0
ok() { echo "ok   $1"; }
ruim() { echo "FALHA $1"; falhas=$((falhas + 1)); }
confere() { if grep -qF -- "$3" "$2"; then ok "$1"; else ruim "$1"; fi; }
ausente() { if grep -qF -- "$3" "$2"; then ruim "$1"; else ok "$1"; fi; }

# PATH fechado: nenhum Flock, PHP, banco ou gerenciador da máquina pode escapar dos stubs.
for cmd in bash git dirname basename tr grep sed awk cp chmod mkdir cksum cut head tail date tee rm rmdir touch cat mktemp mv ls; do
    caminho=$(command -v "$cmd")
    printf '#!/bin/bash\nexec "%s" "$@"\n' "$caminho" > "$temporario/bin/$cmd"
    chmod +x "$temporario/bin/$cmd"
done
# O verificador de rm do Claude Code chama o próximo rm do PATH: no PATH fechado, acharia este atalho.
printf '#!/bin/bash\nPATH=%q exec "%s" "$@"\n' "$PATH" "$(command -v rm)" > "$temporario/bin/rm"
export CHAMADAS="$temporario/chamadas"
for cmd in composer npm pnpm yarn bun php mariadb herd curl ddev; do
    printf '#!/bin/bash\nprintf "%%s %%s\\n" "%s" "$*" >> "$CHAMADAS"\n' "$cmd" > "$temporario/bin/$cmd"
    chmod +x "$temporario/bin/$cmd"
done
export PATH="$temporario/bin"
P="$HOME/projeto"
mkdir -p "$P/.orca"
git -C "$P" init -q -b main
git -C "$P" config user.email t@t
git -C "$P" config user.name t
git -C "$P" config core.autocrlf false
printf 'APP_URL=https://principal.test\nDB_CONNECTION=mysql\nDB_DATABASE=principal\nDB_USERNAME=root\n' > "$P/.env"
printf 'APP_URL=https://principal.test\nDB_CONNECTION=mysql\nDB_DATABASE=principal_test\nDB_USERNAME=root\n' > "$P/.env.testing"
printf '{"scripts":{"build":"vite build"}}\n' > "$P/package.json"
printf '{}\n' > "$P/composer.json"
touch "$P/artisan"
git -C "$P" add artisan package.json composer.json
git -C "$P" commit -qm inicial
printf '.env\n.env.testing\n.orca/\n' >> "$P/.git/info/exclude"

flock_stub() {
    printf '%s\n' '#!/bin/bash' \
        'echo "flock $*" >> "$CHAMADAS"' \
        'if [ "$FLOCK_TIPO" = util ]; then' \
        '    [ "$*" = "--help" ] && { echo "Usage: flock [options] file command"; exit 0; }' \
        '    : > "$1"; exit 1' \
        'fi' \
        '[ "$*" = "--help" ] && { echo "Commands: worktree"; exit 0; }' \
        '[ "$1 $2" = "worktree setup" ] || exit 99' \
        '[ "$FLOCK_RC" = 0 ] && printf "APP_URL=http://ramo.projeto.test\n" > "$3/.env"' \
        'exit "$FLOCK_RC"' > "$temporario/bin/flock"
    chmod +x "$temporario/bin/flock"
}
executa() {
    W="$HOME/$1"
    git -C "$P" worktree add -q "$W" -b "$1"
    : > "$CHAMADAS"
    (cd "$W" && bash "$raiz/skills/worktree-orca/wt-setup.sh") > "$temporario/saida" 2>&1
    st=$?
    [ "$st" = 0 ] || cat "$temporario/saida"
}
export FLOCK_TIPO=app FLOCK_RC=0
flock_stub
executa sucesso
[ "$st" = 0 ] && ok 'Flock: setup sai 0' || ruim 'Flock: setup falhou'
confere 'Flock: modo e URL reais' "$temporario/saida" '| flock | http://ramo.projeto.test'
confere 'Flock: APP_URL preservado' "$W/.env" 'APP_URL=http://ramo.projeto.test'
ausente 'Flock: sem composer install' "$CHAMADAS" 'composer install'
ausente 'Flock: sem npm ci' "$CHAMADAS" 'npm ci'
confere 'Flock: build mantido' "$CHAMADAS" 'npm run build'
confere 'Flock: banco próprio' "$W/.env" 'DB_DATABASE=sucesso'
confere 'Flock: banco de teste próprio' "$W/.env.testing" 'DB_DATABASE=sucesso_test'
confere 'Flock: Redis isolado' "$W/.env" 'REDIS_PREFIX=sucesso_'
confere 'Flock: migração mantida' "$CHAMADAS" 'php artisan migrate --seed --force'
ausente 'Flock: sem herd secure' "$CHAMADAS" 'herd secure'
mkdir -p "$P/.ddev"
touch "$P/.ddev/config.yaml"
ORCA_WORKTREE_PATH="$W" bash "$raiz/skills/worktree-orca/wt-archive.sh" "$P" > "$temporario/archive" 2>&1
[ "$?" = 0 ] && ok 'archive Flock: sai 0' || ruim 'archive Flock: falhou'
[ ! -f "$P/.git/wt-bancos/sucesso" ] && ok 'archive Flock: limpa registro mesmo com DDEV antigo' || ruim 'archive Flock: ignorou registro por DDEV antigo'
ausente 'archive Flock: não apaga DDEV' "$CHAMADAS" 'ddev delete'
[ -d "$W" ] && ok 'archive Flock: pasta fica para Orca' || ruim 'archive Flock: removeu a pasta'
confere 'archive Flock: continua registrado no git' <(git -C "$P" worktree list --porcelain) '/sucesso'
ausente 'archive Flock: não remove pelo Flock' "$CHAMADAS" 'flock worktree remove'
rm "$P/.ddev/config.yaml"
rmdir "$P/.ddev"

printf 'WT_SITES=flock\nWT_INSTALAR="composer install"\n' > "$P/.orca/worktree.conf"
executa instalar_flock
[ "$st" = 0 ] && ok 'Flock com WT_INSTALAR: setup sai 0' || ruim 'Flock com WT_INSTALAR: setup falhou'
ausente 'Flock com WT_INSTALAR: sem composer install' "$CHAMADAS" 'composer install'
confere 'Flock com WT_INSTALAR: build mantido' "$CHAMADAS" 'npm run build'

printf 'WT_SITES=herd\n' > "$P/.orca/worktree.conf"
executa explicito
confere 'ambiente explícito: mantém Herd mesmo com Flock' "$temporario/saida" '| herd |'
ausente 'ambiente explícito: não monta no Flock' "$CHAMADAS" 'flock worktree setup'
mkdir -p "$P/.ddev"
touch "$P/.ddev/config.yaml"
printf 'explicito\n' > "$P/.git/wt-bancos/explicito"
ORCA_WORKTREE_PATH="$W" bash "$raiz/skills/worktree-orca/wt-archive.sh" "$P" > "$temporario/archive" 2>&1
[ "$?" = 0 ] && ok 'archive DDEV sem sites=flock: sai 0' || ruim 'archive DDEV sem sites=flock: falhou'
confere 'archive DDEV sem sites=flock: remove pelo DDEV' "$CHAMADAS" 'ddev delete --omit-snapshot --yes explicito'
rm "$P/.ddev/config.yaml"
rmdir "$P/.ddev"
: > "$P/.orca/worktree.conf"

export FLOCK_TIPO=util
executa util
[ "$st" = 0 ] && ok 'util-linux: setup sai 0' || ruim 'util-linux: setup falhou'
confere 'util-linux: mantém Herd' "$temporario/saida" '| herd |'
confere 'util-linux: instala normalmente' "$CHAMADAS" 'composer install'
ausente 'util-linux: não chama setup Flock' "$CHAMADAS" 'flock worktree setup'
[ ! -e "$W/worktree" ] && ok 'util-linux: detecção não cria arquivo worktree' || ruim 'util-linux: detecção criou arquivo worktree'

printf 'WT_SITES=flock\n' > "$P/.orca/worktree.conf"
executa util_explicito
[ "$st" = 0 ] && ok 'util-linux explícito: setup sai 0' || ruim 'util-linux explícito: setup falhou'
confere 'util-linux explícito: detecta Herd' "$temporario/saida" '| herd |'
[ ! -e "$W/worktree" ] && ok 'util-linux explícito: checagem não cria arquivo worktree' || ruim 'util-linux explícito: checagem criou arquivo worktree'
: > "$P/.orca/worktree.conf"

rm "$temporario/bin/flock"
executa ausente
confere 'sem Flock: mantém Herd' "$temporario/saida" '| herd |'
confere 'sem Flock: mantém npm ci' "$CHAMADAS" 'npm ci --no-fund --no-audit'

printf 'WT_SITES=flock\n' > "$P/.orca/worktree.conf"
executa explicito_sem_flock
[ "$st" = 0 ] && ok 'Flock explícito ausente: setup sai 0' || ruim 'Flock explícito ausente: setup falhou'
confere 'Flock explícito ausente: detecta Herd' "$temporario/saida" '| herd |'
confere 'Flock explícito ausente: avisa o ambiente escolhido' "$temporario/saida" 'WT_SITES=flock, mas o Flock não está instalado: seguindo com herd'
confere 'Flock explícito ausente: serve pelo Herd' "$CHAMADAS" 'herd secure explicito_sem_flock'
: > "$P/.orca/worktree.conf"

export FLOCK_TIPO=app FLOCK_RC=3
flock_stub
executa externo
[ "$st" = 0 ] && ok 'exit 3: setup sai 0' || ruim 'exit 3: setup falhou'
confere 'exit 3: mantém Herd' "$temporario/saida" '| herd |'
confere 'exit 3: serve pelo Herd' "$CHAMADAS" 'herd secure externo'
confere 'exit 3: instala normalmente' "$CHAMADAS" 'composer install'

export FLOCK_RC=1
executa falha
[ "$st" != 0 ] && ok 'exit 1: setup falha' || ruim 'exit 1: setup passou'
confere 'exit 1: orienta recuperação' "$temporario/saida" 'Montagem do Flock falhou: flock worktree setup --again'
ausente 'exit 1: sem instalação concorrente' "$CHAMADAS" 'composer install'

echo
[ "$falhas" = 0 ] && echo 'tudo certo' || { echo "$falhas falha(s)"; exit 1; }
