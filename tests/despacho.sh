#!/bin/bash
# Prova do despacho-orca.sh na Agent tool: Explore só com Haiku; Fable bloqueado; Plan e guia livres; trabalho barrado só num terminal do Orca.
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
r=LIVRE; printf '{"tool_name":"Bash","model":"claude-fable-5-2","tool_input":{"command":"ls"}}' | bash "$raiz/hooks/despacho-orca.sh" 2>/dev/null; [ $? = 2 ] && r=BLOQ
[ "$r" = LIVRE ] && ok 'LIVRE: sessão em Fable fora do tool_input' || ruim 'sessão em Fable barrada pelo campo model da sessão'

# Trabalho de escrita: bloqueado só num terminal do Orca no ar (orca falso no PATH).
falso=$(mktemp -d); printf '#!/bin/sh\nexit 0\n' > "$falso/orca"; chmod +x "$falso/orca"
trabalho='{"subagent_type":"general-purpose","prompt":"implemente X e faça commit"}'
ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" confere BLOQ 'trabalho num terminal do Orca' "$trabalho"
ORCA_CLI_COMMAND= TERM_PROGRAM=zed PATH="$falso:$PATH" confere LIVRE 'trabalho fora do Orca (Zed)' "$trabalho"
ORCA_CLI_COMMAND= TERM_PROGRAM= PATH="$falso:$PATH" confere LIVRE 'trabalho sem TERM_PROGRAM' "$trabalho"
ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" confere LIVRE 'escritor nativo num terminal do Orca' '{"subagent_type":"fluxo-orca:escritor","prompt":"implemente X e faça commit"}'
ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" confere BLOQ 'escritor nativo com Fable' '{"subagent_type":"fluxo-orca:escritor","model":"fable","prompt":"implemente X"}'

# Faixa rápida (Edit/Write): até 3 arquivos de produção ok; 4º bloqueado no coordenador no Orca; worker e fora do Orca livres.
repo=$(mktemp -d)
tpdir=$(mktemp -d)
git init -q "$repo" && (cd "$repo" && git config user.email t@t && git config user.name t && mkdir -p src tests && touch src/a.php src/b.php src/c.php && git add . && git commit -qm init)
tp_coord="$tpdir/coord.jsonl"; echo '{}' > "$tp_coord"
tp_work="$tpdir/work.jsonl"; echo '--dispatch-id ctx_abc123' > "$tp_work"
edit_confere() {
    local r=LIVRE
    printf '{"tool_name":"Edit","transcript_path":"%s","tool_input":{"file_path":"%s"}}' "$2" "$3" | bash "$raiz/hooks/despacho-orca.sh" 2>/dev/null; [ $? = 2 ] && r=BLOQ
    if [ "$r" = "$1" ]; then ok "$1: $4"; else ruim "esperado $1, veio $r: $4"; fi
}
(cd "$repo" && echo 1 > src/a.php && echo 1 > src/b.php)
ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" edit_confere LIVRE "$tp_coord" "$repo/src/c.php" '3º arquivo de produção na faixa rápida'
(cd "$repo" && echo 1 > src/c.php)
ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" edit_confere BLOQ "$tp_coord" "$repo/src/d.php" '4º arquivo de produção no coordenador no Orca'
ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" edit_confere LIVRE "$tp_coord" "$repo/tests/DTest.php" 'arquivo de teste não conta na faixa rápida'
ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" edit_confere LIVRE "$tp_work" "$repo/src/d.php" '4º arquivo liberado para worker do Orca'
tp_coord_tool="$tpdir/coord_tool.jsonl"
cat > "$tp_coord_tool" <<'EOF'
{"type":"user","message":{"content":[{"type":"tool_result","content":"trecho com --dispatch-id ctx_abc123"}]}}
EOF
ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" edit_confere BLOQ "$tp_coord_tool" "$repo/src/d.php" '4º arquivo bloqueado com ctx_ só em tool_result'
ORCA_CLI_COMMAND= TERM_PROGRAM=zed PATH="$falso:$PATH" edit_confere LIVRE "$tp_coord" "$repo/src/d.php" '4º arquivo liberado fora do Orca'
sub_confere() { # esperado agent_type descrição
    local r=LIVRE
    printf '{"tool_name":"Edit","agent_id":"a1","agent_type":"%s","transcript_path":"%s","tool_input":{"file_path":"%s"}}' "$2" "$tp_coord" "$repo/src/d.php" \
        | ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" bash "$raiz/hooks/despacho-orca.sh" 2>/dev/null; [ $? = 2 ] && r=BLOQ
    if [ "$r" = "$1" ]; then ok "$1: $3"; else ruim "esperado $1, veio $r: $3"; fi
}
sub_confere LIVRE 'fluxo-orca:escritor' '4º arquivo liberado para o subagente escritor'
sub_confere BLOQ 'general-purpose' '4º arquivo bloqueado para outro subagente'
rm -rf "$falso" "$repo" "$tpdir"

[ "$falhas" = 0 ] && echo "tudo ok" || { echo "$falhas falha(s)"; exit 1; }
