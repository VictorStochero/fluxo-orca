#!/bin/bash
# Matriz do hook pergunta-interativa.sh (Stop): "?" fora de código, citação, tabela, título e link bloqueia. Uso: bash tests/pergunta.sh
# shellcheck disable=SC2015,SC2016  # ok/ruim não falham; crases são o texto testado
raiz=$(cd "$(dirname "$0")/.." && pwd)
HOOK="$raiz/hooks/pergunta-interativa.sh"
falhas=0; total=0
ok() { total=$((total + 1)); echo "ok    ${1//$'\n'/\~}"; }
ruim() { total=$((total + 1)); falhas=$((falhas + 1)); echo "FALHA ${1//$'\n'/\~}"; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

entrada() { # mensagem [stop_hook_active]
    printf '%s' "$1" | python3 -I -X utf8 -c 'import json,sys; print(json.dumps({"last_assistant_message": sys.stdin.read(), "stop_hook_active": sys.argv[1] == "true"}, ensure_ascii=False))' "${2:-false}"
}
roda() { saida=$(bash "$HOOK" < "$tmp/in"); rc=$?; }
bloqueou() { # a mensagem mostra as duas saídas: a pergunta interativa e a reescrita
    [ "$rc" = 0 ] && printf '%s' "$saida" | python3 -I -X utf8 -c 'import json,sys; d=json.load(sys.stdin); r=d["reason"]; sys.exit(not (d["decision"] == "block" and "AskUserQuestion" in r and " ask " in r and "afirmação" in r))' 2>/dev/null
}
bloqueia() { entrada "$2" > "$tmp/in"; roda; bloqueou && ok "$1" || ruim "$1 (rc=$rc saida=$saida)"; }
livre_crua() { printf '%s' "$2" > "$tmp/in"; roda; [ "$rc" = 0 ] && [ -z "$saida" ] && ok "$1" || ruim "$1 (rc=$rc saida=$saida)"; }
livre() { livre_crua "$1" "$(entrada "$2" "${3:-false}")"; }

bloqueia 'pergunta no fim' $'Fiz o commit.\n\nPosso enviar a branch `x`?'
bloqueia 'pergunta com texto depois' $'Apago o banco?\n\nOs testes passaram.'
bloqueia 'pergunta retórica volta' 'Tem risco? Baixo.'
bloqueia 'pergunta retórica em negrito' $'**O que a trava confirma?**\n\nO fim do turno.'
bloqueia 'pergunta em item de lista' $'Falta decidir:\n\n- Qual nome usar?\n- A cor.'
bloqueia 'pergunta entre parênteses' '(Posso enviar?)'
bloqueia 'aspas simples não são citação' "Posso usar o nome 'azul'?"
bloqueia 'inglês' 'Want me to push?'
bloqueia 'acento e aspas: saída continua JSON' 'Posso apagar o "índice" \ órfão — confirma?'
bloqueia 'pergunta antes de cerca sem fechamento' $'Posso subir?\n\n```\nlog'
bloqueia 'pergunta depois de cerca fechada' $'```\nlog\n```\nPosso subir?'
bloqueia 'três crases na mesma linha não abrem cerca' $'O trecho ```x = 1``` ficou.\nPosso subir?'
bloqueia 'pergunta depois de citação' $'> Posso enviar?\n\nPosso apagar?'
bloqueia 'pergunta que termina num endereço' 'Abro o https://exemplo.dev/pr?'
bloqueia 'aspa solta não engole o parágrafo seguinte' $'A tela tem 5".\n\nApago o banco?\n\nO "resto" fica.'
bloqueia 'crase solta não engole a linha seguinte' $'O sinal ` sobrou.\nApago o banco? `agora`'
# O marcador de lista não esconde a estrutura da linha; dentro de cerca ele é conteúdo.
bloqueia 'pergunta depois de cerca aberta em item numerado' $'Veja:\n1. ```bash\n   ls\n   ```\nSubo o PR?'
bloqueia 'pergunta depois de cerca aberta em item com traço' $'Veja:\n- ```bash\n  ls\n  ```\nSubo o PR?'
livre 'cerca em item numerado' $'1. ```js\n   a ? b : c\n   ```\nFeito.'
livre 'cerca em item com traço' $'- ```js\n  a ? b : c\n  ```\nFeito.'
livre 'cerca em lista dentro de lista' $'- - ```\n    a ? b\n    ```\nFeito.'
livre 'item de lista dentro de cerca não fecha a cerca' $'```\n- ```\nPosso enviar?\n```\nPronto.'
livre 'citação em item' '- > Subo?'
livre 'citação em lista dentro de lista' '  * 1) > Subo?'
livre 'tabela em item' '1. | a? |'
livre 'título em item' '- ## O que muda?'

# Sem "?" a trava não age: pedido em texto fica com a regra escrita.
for m in 'Commit feito. 3 testes, 9 asserções.' 'Aguardo sua aprovação.' 'Me diga qual prefere.' 'Escolha uma opção: A ou B.' 'Falta uma decisão sua.'; do
    livre "sem interrogação: $m" "$m"
done
livre 'bloco cercado' $'Exemplo:\n\n```\nPosso enviar?\n```'
livre 'cerca ~~~' $'Exemplo:\n\n~~~bash\nPosso enviar?\n~~~'
livre 'cerca de quatro crases com três dentro' $'````\n```\nPosso enviar?\n```\n````\nPronto.'
livre 'crase de código' 'O texto barrado era `Posso enviar?`.'
livre 'citação com >' $'O dono escreveu:\n\n> Posso enviar?'
livre 'aspas retas' 'O recado foi "Posso enviar?" e ficou registrado.'
livre 'aspas curvas' 'O recado foi “Posso enviar?” e ficou registrado.'
livre 'aspas angulares' 'Ele escreveu: «Posso enviar?»'
livre 'citação que quebra a linha' $'O recado foi "Posso enviar\ne apagar?" e ficou registrado.'
livre 'tabela' $'Casos:\n\n| entrada |\n|---|\n| Posso enviar? |'
livre 'título' $'## O que muda?\n\nO hook novo entra em Stop.'
livre 'texto de link' 'Ver [Quem pintou a porta?](https://exemplo.dev/a).'
livre 'endereço de link' 'Ver [o pedido](https://exemplo.dev/a?aba=2).'
livre 'endereço de link com parênteses' 'Ver [a página](https://exemplo.dev/a_(b)?c=1).'
livre 'endereço solto' 'Publicado em https://exemplo.dev/a?aba=2 hoje.'
livre 'endereço entre sinais' 'Publicado em <https://exemplo.dev/a?aba=2>.'
livre 'stop_hook_active' 'Posso enviar?' true

livre_crua 'entrada vazia' ''
livre_crua 'JSON quebrado' '{"last_assistant_message": "Posso?'
livre_crua 'JSON não é objeto' '["Posso?"]'
livre_crua 'sem o campo' '{"stop_hook_active": false}'
livre_crua 'campo não é texto' '{"last_assistant_message": null}'

mkdir "$tmp/bin"; ln -s "$(command -v cat)" "$tmp/bin/cat"
entrada 'Posso enviar?' > "$tmp/in"
saida=$(PATH="$tmp/bin" "$BASH" "$HOOK" < "$tmp/in" 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$saida" ] && ok 'sem python' || ruim "sem python (rc=$rc saida=$saida)"

linear() { # descrição expressão-Python-da-mensagem
    python3 -c "import json; print(json.dumps({'last_assistant_message': $2 + ' Posso enviar?'}))" > "$tmp/in"
    local ini ms; ini=$(date +%s%N); roda; ms=$(( ($(date +%s%N) - ini) / 1000000 ))
    bloqueou && [ "$ms" -lt 1000 ] && ok "$1 (${ms} ms)" || ruim "$1 (rc=$rc ${ms} ms)"
}
linear '200 mil caracteres' "'a\n\n\n' * 40000 + '*' * 40000 + '\n' * 40000"
linear 'muitos links abertos sem espaço' "'[](' * 60000 + '\n\n'"
linear 'muitas crases, aspas e colchetes' "'a' + '\x60' * 60001 + '\n\n' + chr(8220) * 60000 + '\n\n' + '[' * 60000 + '\n\n'"
linear 'um endereço enorme' "'x' * 200000 + '://' + 'y' * 200000 + ' '"

python3 -c 'import json,sys
stop = json.load(open(sys.argv[1]))["hooks"]["Stop"]
h = [x for g in stop for x in g["hooks"]]
c = [x["command"] for x in h]
i = next(n for n, v in enumerate(c) if "pergunta-interativa.sh" in v)
assert "fim-worker.sh" in c[i - 1] and i > 0 and h[i]["timeout"] == 10' "$raiz/hooks/hooks.json" 2>/dev/null \
    && ok 'hooks.json registra em Stop depois do fim-worker' || ruim 'hooks.json registra em Stop depois do fim-worker'

echo "$total casos, $falhas falhas"
[ "$falhas" = 0 ]
