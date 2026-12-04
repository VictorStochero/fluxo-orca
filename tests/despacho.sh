#!/bin/bash
# Prova do despacho-orca.sh na Agent tool: Explore só com Haiku; Fable bloqueado; Plan e guia livres.
# Uso: bash tests/despacho.sh
raiz=$(cd "$(dirname "$0")/.." && pwd)
falhas=0
ok() { echo "ok   $1"; }
ruim() { echo "FALHA $1"; falhas=$((falhas + 1)); }

confere() { # esperado(BLOQ|LIVRE) descrição tool_input
    local r=LIVRE
    printf '{"tool_name":"Agent","tool_input":%s}' "$3" | bash "$raiz/hooks/despacho-orca.sh" 2>/dev/null; [ $? = 2 ] && r=BLOQ
    if [ "$r" = "$1" ]; then ok "$1: $2"; else ruim "esperado $1, veio $r: $2"; fi
}

confere BLOQ 'Explore sem model' '{"subagent_type":"Explore","prompt":"ache X"}'
confere BLOQ 'Explore com opus' '{"subagent_type":"Explore","model":"opus","prompt":"ache X"}'
confere BLOQ 'Explore com model haiku só no texto do prompt' '{"subagent_type":"Explore","prompt":"use \"model\": \"haiku\""}'
confere LIVRE 'Explore com haiku' '{"subagent_type":"Explore","model":"haiku","prompt":"ache X"}'
confere LIVRE 'Plan sem model' '{"subagent_type":"Plan","prompt":"planeje X"}'
confere LIVRE 'claude-code-guide' '{"subagent_type":"claude-code-guide","prompt":"como faço X"}'
confere BLOQ 'Fable' '{"subagent_type":"Plan","model":"fable","prompt":"planeje X"}'

[ "$falhas" = 0 ] && echo "tudo ok" || { echo "$falhas falha(s)"; exit 1; }
