#!/bin/bash
# Prova do hooks/banco-de-teste.sh e do aviso do wt-setup.sh. Repositórios e HOME temporários, mariadb falso.
# Uso: bash tests/banco-de-teste.sh
# Os comandos testados vão literais (~, $HOME entre aspas simples), que é o que o hook recebe.
# shellcheck disable=SC2088,SC2016,SC2015
raiz=$(cd "$(dirname "$0")/.." && pwd)
HOME=$(cd "$(mktemp -d)" && pwd -P); export HOME
trap 'rm -rf "$HOME"' EXIT
falhas=0
ok() { echo "ok   $1"; }
ruim() { echo "FALHA $1"; falhas=$((falhas + 1)); }

env_de_banco() { # arquivo host porta [usuário]: host ou porta vazios ficam de fora
    { echo DB_CONNECTION=mariadb; [ -z "$2" ] || echo "DB_HOST=$2"; [ -z "$3" ] || echo "DB_PORT=$3"
      echo DB_DATABASE=proj; echo "DB_USERNAME=${4:-usuario_secreto}"; echo DB_PASSWORD=senha_secreta; } > "$1"
}
DEV=lerd-mariadb-11-4
TST=lerd-mariadb-teste

P="$HOME/proj"; mkdir -p "$P" "$HOME/fora"
git -C "$P" init -q -b main && git -C "$P" config user.email t@t && git -C "$P" config user.name t
echo x > "$P/a"; git -C "$P" add a && git -C "$P" commit -qm i
git -C "$P" worktree add -q "$HOME/wt" -b wt
W="$HOME/wt"
padrao() { # principal com servidor de testes separado; worktree com o teste no servidor de desenvolvimento
    env_de_banco "$P/.env" $DEV 3306; env_de_banco "$P/.env.testing" $TST 3306
    env_de_banco "$W/.env" $DEV 3306; env_de_banco "$W/.env.testing" $DEV 3306
}
padrao

texto() { local t=${1//\\/\\\\}; t=${t//\"/\\\"}; printf '%s' "${t//$'\n'/\\n}"; }
roda() { # json -> status; mensagem em $HOME/err
    printf '%s' "$1" | (cd "$HOME/fora" && bash "$raiz/hooks/banco-de-teste.sh") 2> "$HOME/err"
}
status() { # BLOQ|LIVRE json descrição
    local r st
    roda "$2"; st=$?
    case $st in 0) r=LIVRE ;; 2) r=BLOQ ;; *) r="status $st" ;; esac
    if [ "$r" = "$1" ]; then ok "$1: $3"; else ruim "esperado $1, veio $r: $3"; fi
}
confere() { # BLOQ|LIVRE comando [descrição] [cwd]
    status "$1" "$(printf '{"tool_name":"Bash","cwd":"%s","tool_input":{"command":"%s","description":"x"}}' "${4:-$W}" "$(texto "$2")")" "${3:-$2}"
}
lerd() { # BLOQ|LIVRE path descrição
    status "$1" "$(printf '{"tool_name":"mcp__lerd__test","cwd":"%s","tool_input":{%s}}' "$P" "${2:+\"path\":\"$2\"}")" "$3"
}

echo '== barra =='
confere BLOQ 'php artisan test'
if grep -qF "DB_HOST=$TST DB_PORT=3306" "$HOME/err" && grep -qF "$P/.env.testing" "$HOME/err"; then ok 'mensagem diz o endereço e onde está'
else ruim "mensagem sem o endereço: $(cat "$HOME/err")"; fi
grep -q secret "$HOME/err" && ruim 'mensagem vazou usuário ou senha' || ok 'mensagem sem usuário nem senha'
confere BLOQ 'php8.4 artisan test --compact tests/a'
confere BLOQ '~/.agents/bin/agent-pool test -- php artisan test --compact tests/a'
confere BLOQ '$HOME/.agents/bin/agent-pool test -- vendor/bin/pest'
confere BLOQ 'vendor/bin/pest tests/a'
confere BLOQ './vendor/bin/phpunit'
confere BLOQ 'php vendor/bin/paratest -p4'
confere BLOQ 'composer test'
confere BLOQ 'composer run test'
confere BLOQ 'lerd artisan test'
confere BLOQ './vendor/bin/sail test'
confere BLOQ 'composer install && php artisan test'
confere BLOQ 'php artisan test 2>&1 | tail -20'
confere BLOQ 'php artisan migrate --env=testing'
confere BLOQ 'php artisan migrate:fresh --seed --env=testing --force'
lerd BLOQ "$W" 'ferramenta test do Lerd com path'

echo '== passa: não é teste =='
confere LIVRE 'git status'
confere LIVRE 'npm run build'
confere LIVRE 'php artisan migrate'
confere LIVRE 'php artisan tinker --execute=1'
confere LIVRE '~/.agents/bin/agent-pool test -- npm test'
confere LIVRE 'composer test:lint'
confere LIVRE 'cat vendor/bin/pest'
confere LIVRE 'git commit -m "roda php artisan test"'
confere LIVRE 'git commit -m "ajuste; php artisan test passa"'
confere LIVRE "git commit -m 'antes && vendor/bin/pest'"
confere LIVRE $'git commit -m "$(cat <<\'EOF\'\nfix: x\n\nphp artisan test\nEOF\n)"' 'heredoc de commit que cita o teste'
confere LIVRE $'cat > spec.md <<\'EOF\'\nRode: cd app && php artisan test --compact tests/a\nEOF' 'heredoc de spec que cita o teste'
confere LIVRE 'php artisan test --list-tests'
confere LIVRE 'php artisan test --help'
confere LIVRE 'vendor/bin/pest --version'
confere LIVRE 'cd ../outro && php artisan test' 'cd no comando: não se sabe a pasta'
lerd LIVRE '' 'ferramenta test do Lerd sem path, no checkout principal'

echo '== passa: projeto ou dúvida =='
env_de_banco "$W/.env.testing" $TST 3306
confere LIVRE 'php artisan test' '.env.testing já no servidor separado'
padrao; env_de_banco "$P/.env.testing" $DEV 3306
confere LIVRE 'php artisan test' 'um servidor só, no principal também'
env_de_banco "$W/.env.testing" $TST 3306; env_de_banco "$W/.env" $TST 3306
confere LIVRE 'php artisan test' 'principal com um servidor só e worktree em outro'
padrao; env_de_banco "$P/.env.testing" $DEV 3306 outro
confere LIVRE 'php artisan test' 'mesmo servidor com outro usuário'
padrao; env_de_banco "$P/.env" localhost 3306; env_de_banco "$P/.env.testing" 127.0.0.1 3306
env_de_banco "$W/.env" localhost 3306; env_de_banco "$W/.env.testing" localhost 3306
confere LIVRE 'php artisan test' 'localhost e 127.0.0.1 são o mesmo servidor'
env_de_banco "$P/.env" $DEV 3306; env_de_banco "$W/.env" $DEV 3306; env_de_banco "$W/.env.testing" $DEV 3306
confere LIVRE 'php artisan test' '127.0.0.1 e nome de contêiner na mesma porta: pode ser o mesmo'
padrao; rm "$W/.env.testing"
confere LIVRE 'php artisan test' 'sem .env.testing'
padrao; rm "$P/.env.testing"
confere LIVRE 'php artisan test' 'principal sem .env.testing'
padrao; env_de_banco "$W/.env.testing" '' 3306
confere LIVRE 'php artisan test' 'sem host'
padrao; env_de_banco "$W/.env.testing" $DEV ''
confere LIVRE 'php artisan test' 'sem porta'
padrao; echo "DB_URL=mysql://u:s@$TST:3306/x" >> "$W/.env.testing"
confere LIVRE 'php artisan test' 'URL manda no destino'
padrao; sed -i 's/mariadb$/sqlite/' "$W/.env.testing"
confere LIVRE 'php artisan test' 'sqlite'
padrao; chmod 000 "$W/.env.testing"
confere LIVRE 'php artisan test' 'arquivo ilegível'
chmod 600 "$W/.env.testing"
env_de_banco "$HOME/fora/.env" $DEV 3306; env_de_banco "$HOME/fora/.env.testing" $DEV 3306
confere LIVRE 'php artisan test' 'fora de repositório git' "$HOME/fora"

echo '== aviso do setup =='
mkdir -p "$HOME/bin"; printf '#!/bin/bash\necho "$*" >> "$HOME/sql"\n' > "$HOME/bin/mariadb"; chmod +x "$HOME/bin/mariadb"
prepara() { # nome porta-do-teste: worktree novo de um principal com o teste nessa porta
    env_de_banco "$P/.env" 127.0.0.1 3306; env_de_banco "$P/.env.testing" 127.0.0.1 "$2"
    git -C "$P" worktree add -q "$HOME/$1" -b "$1"
    (cd "$HOME/$1" && PATH="$HOME/bin:$PATH" bash "$raiz/skills/worktree-orca/wt-setup.sh") > "$HOME/saida" 2>&1
}
aviso='o banco de teste fica no mesmo servidor do .env'
prepara wt-igual 3306; st=$?
[ $st = 0 ] && grep -qF "$aviso" "$HOME/saida" && grep -qF 'wt_igual_test' "$HOME/sql" \
    && ok 'setup no servidor de desenvolvimento: avisa e continua' || ruim "setup sem o aviso ou parou ($st): $(cat "$HOME/saida")"
prepara wt-separado 3307; st=$?
[ $st = 0 ] && ! grep -qF "$aviso" "$HOME/saida" && ok 'setup com servidor de teste separado: sem aviso' \
    || ruim "setup separado avisou ou parou ($st): $(cat "$HOME/saida")"

echo; [ $falhas = 0 ] && echo "tudo certo" || { echo "$falhas falha(s)"; exit 1; }
