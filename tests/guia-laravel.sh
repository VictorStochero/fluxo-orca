#!/bin/bash
# Trava do guia Laravel (guia-laravel.sh): só skill carregado libera a edição de .php. Uso: bash tests/guia-laravel.sh
raiz=$(cd "$(dirname "$0")/.." && pwd)
falhas=0; total=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
git init -q "$tmp/app" && echo '{"require":{"laravel/framework":"^13.0"}}' > "$tmp/app/composer.json"

chamada='{"message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Skill","input":{"skill":"laravel-best-practices"}}]}}'

# caso <nome> <saída esperada> <arquivo> <linha do histórico>...
caso() {
    local nome=$1 esperado=$2 arquivo=$3 veio; shift 3
    total=$((total + 1))
    printf '%s\n' "$@" > "$tmp/t.jsonl"
    printf '{"transcript_path":"%s","tool_name":"Edit","tool_input":{"file_path":"%s"}}' "$tmp/t.jsonl" "$tmp/app/$arquivo" \
        | bash "$raiz/hooks/guia-laravel.sh" 2> "$tmp/erro"
    veio=$?
    if [ "$veio" = "$esperado" ]; then echo "ok    $nome"; else falhas=$((falhas + 1)); echo "FALHA $nome: esperado $esperado, veio $veio"; fi
}

caso 'sem invocar o skill: bloqueia' 2 X.php '{"message":{"role":"user","content":"oi"}}'
caso 'skill não instalado (Unknown skill): bloqueia' 2 X.php "$chamada" \
    '{"message":{"role":"user","content":[{"type":"tool_result","content":"<tool_use_error>Unknown skill: laravel-best-practices</tool_use_error>","is_error":true,"tool_use_id":"t1"}]}}'
total=$((total + 1))
if grep -q 'boost:install --skills' "$tmp/erro"; then echo 'ok    a recusa diz como instalar o skill'; else falhas=$((falhas + 1)); echo 'FALHA a recusa diz como instalar o skill'; fi
caso 'carregamento só citado na saída de outro comando: bloqueia' 2 X.php "$chamada" \
    '{"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t2","content":"{\"content\":\"Launching skill: laravel-best-practices\"}"}]}}'
caso 'skill carregado: libera' 0 X.php "$chamada" \
    '{"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"Launching skill: laravel-best-practices"}]}}'
caso 'mensagem impressa por outro comando: bloqueia' 2 X.php "$chamada" \
    '{"message":{"role":"assistant","content":[{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"echo"}}]}}' \
    '{"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t2","content":"Launching skill: laravel-best-practices"}]}}'
caso 'mensagem gravada por Write: bloqueia' 2 X.php "$chamada" \
    '{"message":{"role":"assistant","content":[{"type":"tool_use","id":"t2","name":"Write","input":{"file_path":"/x","content":"Launching skill: laravel-best-practices"}}]}}'
caso 'skill carregado de um plugin: libera' 0 X.php \
    '{"message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Skill","input":{"skill":"boost:laravel-best-practices"}}]}}' \
    '{"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"Launching skill: boost:laravel-best-practices"}]}}'
caso 'arquivo que não é .php: libera' 0 x.md '{"message":{"role":"user","content":"oi"}}'

echo "$((total - falhas))/$total"
[ "$falhas" -eq 0 ]
