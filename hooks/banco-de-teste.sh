#!/bin/bash
# PreToolUse (Bash|PowerShell e a tool test do Lerd): barra teste no servidor do .env quando o checkout principal tem um
# servidor de testes separado. Na dúvida, passa. Limite: só as formas comuns; cd, heredoc, variável, bash -c e phpunit.xml ficam fora.
in=$(cat)
campo() { printf '%s' "$in" | grep -oE "\"$1\"[[:space:]]*:[[:space:]]*\"([^\"\\\\]|\\\\.)*\"" | head -1 | sed -E 's/^"[^"]*"[[:space:]]*:[[:space:]]*"//; s/"$//; s#\\\\#/#g'; }
case $(campo tool_name) in
    mcp__*__test) pasta=$(campo path) ;;
    *)  # Texto entre aspas sai antes: citar um teste não é rodar.
        cmd=$(campo command | sed -E "s/\\\\\"([^\\\\]|\\\\[^\"])*\\\\\"/_/g; s/'[^']*'/_/g")
        inicio='(^|;|&&|\|\|) *'
        printf '%s' "$cmd" | grep -qE "${inicio}(cd|pushd) " && exit 0
        # Heredoc é texto; listar e pedir informação não rodam teste.
        printf '%s' "$cmd" | grep -qE '<<|(^| )--(list-tests|help|version)($|[ ;&|)<>]|\\)' && exit 0
        php='(php[0-9.]* )?(\./)?(vendor/bin/(pest|phpunit|paratest)|artisan (test|migrate(:fresh|:refresh|:rollback|:reset)?( [^;&|]*)? --env[= ]testing))'
        outros='composer (run )?test|(lerd|(\./)?(vendor/bin/)?sail) (artisan )?(test|pest)'
        printf '%s' "$cmd" | grep -qE "${inicio}([^ ]*agent-pool test -- )?($php|$outros)(\$|[ ;&|)<>]|\\\\)" || exit 0 ;;
esac
pasta=${pasta:-$(campo cwd)}
# shellcheck source=/dev/null
. "$(dirname "${BASH_SOURCE[0]}")/../skills/worktree-orca/wt-lib.sh" 2>/dev/null || exit 0
servidor() { # .env -> host:porta; falha sem os dois valores ou quando URL, socket ou sqlite mandam no destino
    local h p
    [ "$(env_de "$1" DB_CONNECTION)" != sqlite ] && [ -z "$(env_de "$1" DB_URL)$(env_de "$1" DATABASE_URL)$(env_de "$1" DB_SOCKET)" ] || return 1
    h=$(env_de "$1" DB_HOST); h=${h%%[[:space:]]*}
    p=$(env_de "$1" DB_PORT); p=${p%%[[:space:]]*}
    case $h in localhost|::1|0.0.0.0) h=127.0.0.1 ;; esac
    [ -n "$h" ] && [[ $p =~ ^[0-9]+$ ]] && printf '%s:%s' "$h" "$p"
}
comum=$(git -C "$pasta" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) && [ "${comum##*/}" = .git ] || exit 0
sub=$(git -C "$pasta" rev-parse --show-prefix)
principal=${comum%/.git}/${sub%/}; principal=${principal%/}
meu=$(servidor "$pasta/.env.testing") && dev=$(servidor "$pasta/.env") && [ "$meu" = "$dev" ] || exit 0
teste=$(servidor "$principal/.env.testing") && dele=$(servidor "$principal/.env") && [ "$teste" != "$dele" ] && [ "$teste" != "$meu" ] || exit 0
# 127.0.0.1 e um nome sem ponto (contêiner) na mesma porta podem ser o mesmo servidor: não dá para saber.
if [ "${teste##*:}" = "${dele##*:}" ]; then
    case "${teste%:*} ${dele%:*}" in
        "127.0.0.1 "*) [[ ${dele%:*} == *.* ]] || exit 0 ;;
        *" 127.0.0.1") [[ ${teste%:*} == *.* ]] || exit 0 ;;
    esac
fi
echo "Teste bloqueado: o .env.testing de $pasta aponta para o servidor do .env (desenvolvimento), e o checkout principal tem um servidor de testes separado. Ponha nele DB_HOST=${teste%:*} DB_PORT=${teste##*:} (como em $principal/.env.testing), crie nesse servidor o banco de teste e rode de novo. Não reformule o comando para escapar deste hook." >&2
exit 2
