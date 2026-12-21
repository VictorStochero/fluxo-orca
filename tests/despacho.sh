#!/bin/bash
# Prova do despacho-orca.sh na Agent tool: Explore só com Haiku; Fable bloqueado; Plan e guia livres; trabalho barrado só num terminal do Orca.
# Uso: bash tests/despacho.sh
raiz=$(cd "$(dirname "$0")/.." && pwd)
# HOOK sobrescreve o hook testado (prova de que os casos novos falham na versão da base).
HOOK=${HOOK:-$raiz/hooks/despacho-orca.sh}
falhas=0
ok() { echo "ok   $1"; }
ruim() { echo "FALHA $1"; falhas=$((falhas + 1)); }

confere() { # esperado(BLOQ|LIVRE) descrição tool_input; TP=<transcript> opcional
    local r=LIVRE
    printf '{"tool_name":"Agent","transcript_path":"%s","tool_input":%s}' "${TP:-}" "$3" | bash "$HOOK" 2>/dev/null; [ $? = 2 ] && r=BLOQ
    if [ "$r" = "$1" ]; then ok "$1: $2"; else ruim "esperado $1, veio $r: $2"; fi
}

confere BLOQ 'Explore sem model' '{"subagent_type":"Explore","prompt":"ache X"}'
confere BLOQ 'Explore com opus' '{"subagent_type":"Explore","model":"opus","prompt":"ache X"}'
confere BLOQ 'Explore com model haiku só no texto do prompt' '{"subagent_type":"Explore","prompt":"use \"model\": \"haiku\""}'
confere LIVRE 'Explore com haiku' '{"subagent_type":"Explore","model":"haiku","prompt":"ache X"}'
confere LIVRE 'Plan sem model' '{"subagent_type":"Plan","prompt":"planeje X"}'
confere LIVRE 'claude-code-guide' '{"subagent_type":"claude-code-guide","prompt":"como faço X"}'
confere BLOQ 'Fable' '{"subagent_type":"Plan","model":"fable","prompt":"planeje X"}'
r=LIVRE; printf '{"tool_name":"Bash","model":"claude-fable-5-2","tool_input":{"command":"ls"}}' | bash "$HOOK" 2>/dev/null; [ $? = 2 ] && r=BLOQ
[ "$r" = LIVRE ] && ok 'LIVRE: sessão em Fable fora do tool_input' || ruim 'sessão em Fable barrada pelo campo model da sessão'

# Trabalho de escrita: bloqueado só num terminal do Orca no ar (orca falso no PATH).
falso=$(mktemp -d); printf '#!/bin/sh\nexit 0\n' > "$falso/orca"; chmod +x "$falso/orca"
trabalho='{"subagent_type":"general-purpose","prompt":"implemente X e faça commit"}'
ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" confere BLOQ 'trabalho num terminal do Orca' "$trabalho"
ORCA_CLI_COMMAND= TERM_PROGRAM=zed PATH="$falso:$PATH" confere LIVRE 'trabalho fora do Orca (Zed)' "$trabalho"
ORCA_CLI_COMMAND= TERM_PROGRAM= PATH="$falso:$PATH" confere LIVRE 'trabalho sem TERM_PROGRAM' "$trabalho"
ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" confere BLOQ 'escritor nativo num terminal do Orca sem faixa rápida' '{"subagent_type":"fluxo-orca:escritor","prompt":"implemente X e faça commit"}'
ORCA_CLI_COMMAND= TERM_PROGRAM=zed PATH="$falso:$PATH" confere LIVRE 'escritor nativo fora do Orca' '{"subagent_type":"fluxo-orca:escritor","prompt":"implemente X"}'
ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" confere BLOQ 'escritor nativo com Fable' '{"subagent_type":"fluxo-orca:escritor","model":"fable","prompt":"implemente X"}'

# Despacho rígido: lista fixa de subagentes, faixa rápida pedida pelo dono, skill delegacao, worktree pelo Orca.
tp2=$(mktemp -d)
user() { printf '{"type":"user","message":{"role":"user","content":%s}}\n' "$1"; }
user '"oi, tarefa nova"' > "$tp2/sem.jsonl"
{ user '"quando eu peço Faixa Rápida, libera"'; } > "$tp2/faixa.jsonl"
{ user '[{"type":"tool_result","content":"faixa rápida"}]'; } > "$tp2/resultado.jsonl"
{ printf '{"type":"user","isMeta":true,"message":{"content":"faixa rápida"}}\n'; user '[{"type":"text","text":"<system-reminder>faixa rápida</system-reminder>"}]'; } > "$tp2/meta.jsonl"
{ user '"oi"'; printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","input":{"skill":"fluxo-orca:delegacao"}}]}}\n'; } > "$tp2/skill.jsonl"
{ user '"oi"'; printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","input":{"skill":"delegacao"}}]}}\n'; } > "$tp2/skill-curta.jsonl"
orca=(env ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH")
agente() { # esperado descrição tool_input transcript
    local r=LIVRE; printf '{"tool_name":"Agent","transcript_path":"%s","tool_input":%s}' "${4:-}" "$3" | "${orca[@]}" bash "$HOOK" 2>/dev/null; [ $? = 2 ] && r=BLOQ
    if [ "$r" = "$1" ]; then ok "$1: $2"; else ruim "esperado $1, veio $r: $2"; fi
}
agente BLOQ 'general-purpose sem palavra-chave no Orca' '{"subagent_type":"general-purpose","prompt":"faça a tarefa X"}' "$tp2/sem.jsonl"
agente BLOQ 'sem subagent_type (general-purpose) sem palavra-chave' '{"prompt":"faça a tarefa X"}' "$tp2/sem.jsonl"
agente BLOQ 'prompt reescrito sem palavras-chave' '{"subagent_type":"fork","prompt":"altere o arquivo Y conforme o plano"}' "$tp2/sem.jsonl"
agente BLOQ 'fluxo-orca:revisor' '{"subagent_type":"fluxo-orca:revisor","prompt":"olhe o diff"}' "$tp2/sem.jsonl"
agente BLOQ 'claude (catch-all)' '{"subagent_type":"claude","prompt":"faça Y"}' "$tp2/sem.jsonl"
agente LIVRE 'web-fetch' '{"subagent_type":"web-fetch","prompt":"leia a URL"}' "$tp2/sem.jsonl"
agente LIVRE 'statusline-setup' '{"subagent_type":"statusline-setup","prompt":"configure"}' "$tp2/sem.jsonl"
agente BLOQ 'escritor sem faixa rápida' '{"subagent_type":"fluxo-orca:escritor","prompt":"faça X"}' "$tp2/sem.jsonl"
agente LIVRE 'escritor com faixa rápida pedida (caixa e acento livres)' '{"subagent_type":"fluxo-orca:escritor","prompt":"faça X"}' "$tp2/faixa.jsonl"
agente BLOQ 'faixa rápida só em tool_result não libera o escritor' '{"subagent_type":"fluxo-orca:escritor","prompt":"faça X"}' "$tp2/resultado.jsonl"
agente BLOQ 'faixa rápida só em isMeta/system-reminder não libera o escritor' '{"subagent_type":"fluxo-orca:escritor","prompt":"faça X"}' "$tp2/meta.jsonl"
agente BLOQ 'escritor sem transcript legível (fail-closed)' '{"subagent_type":"fluxo-orca:escritor","prompt":"faça X"}' "$tp2/nao-existe.jsonl"
agente BLOQ 'escritor sem transcript_path (fail-closed)' '{"subagent_type":"fluxo-orca:escritor","prompt":"faça X"}' ""
printf '{"tool_name":"Agent","tool_input":{"subagent_type":"general-purpose","prompt":"X"}}' | "${orca[@]}" bash "$HOOK" 2>&1 >/dev/null | grep -qF 'Não reformule a chamada para escapar deste hook: faça o que a mensagem pede ou pergunte ao usuário.' \
    && ok 'mensagem anti-contorno presente' || ruim 'mensagem anti-contorno ausente'

bash_confere() { # esperado descrição comando transcript
    local r=LIVRE; printf '{"tool_name":"Bash","transcript_path":"%s","tool_input":{"command":"%s"}}' "${4:-}" "$3" | "${orca[@]}" bash "$HOOK" 2>/dev/null; [ $? = 2 ] && r=BLOQ
    if [ "$r" = "$1" ]; then ok "$1: $2"; else ruim "esperado $1, veio $r: $2"; fi
}
ws='orca orchestration worker-start --spec-file ~/.cache/handoff/t/spec.md --worktree new-child'
bash_confere BLOQ 'worker-start sem a skill delegacao' "$ws" "$tp2/sem.jsonl"
bash_confere LIVRE 'worker-start com a skill delegacao' "$ws" "$tp2/skill.jsonl"
bash_confere LIVRE 'worker-start com a skill sem prefixo' "$ws" "$tp2/skill-curta.jsonl"
bash_confere BLOQ 'worker-start sem transcript legível' "$ws" "$tp2/nao-existe.jsonl"
bash_confere BLOQ 'orca-libera.sh --cria sem a skill delegacao' 'bash ~/.cache/orca-libera.sh --cria --worktree path:/x --title t' "$tp2/sem.jsonl"
bash_confere LIVRE 'orca-libera.sh --cria com a skill delegacao' 'bash ~/.cache/orca-libera.sh --cria --worktree path:/x --title t' "$tp2/skill.jsonl"
bash_confere LIVRE 'texto que só cita worker-start (echo)' 'echo worker-start' "$tp2/sem.jsonl"
bash_confere BLOQ 'git worktree add no coordenador' 'git worktree add ../wt -b fix/x' "$tp2/skill.jsonl"
bash_confere LIVRE 'git worktree list' 'git worktree list' "$tp2/sem.jsonl"
r=LIVRE; printf '{"tool_name":"Bash","transcript_path":"%s","tool_input":{"command":"git worktree add ../wt"}}' "$tp2/sem.jsonl" | ORCA_CLI_COMMAND= TERM_PROGRAM=zed PATH="$falso:$PATH" bash "$HOOK" 2>/dev/null; [ $? = 2 ] && r=BLOQ
[ "$r" = LIVRE ] && ok 'LIVRE: git worktree add fora do Orca' || ruim 'git worktree add barrado fora do Orca'
rm -rf "$tp2"

# Faixa rápida (Edit/Write): até 3 arquivos de produção ok; 4º bloqueado no coordenador no Orca; worker e fora do Orca livres.
repo=$(mktemp -d)
tpdir=$(mktemp -d)
git init -q "$repo" && (cd "$repo" && git config user.email t@t && git config user.name t && mkdir -p src tests && touch src/a.php src/b.php src/c.php && git add . && git commit -qm init)
tp_coord="$tpdir/coord.jsonl"; printf '{"type":"user","message":{"content":"use a faixa rápida"}}\n' > "$tp_coord"
tp_sem="$tpdir/sem.jsonl"; printf '{"type":"user","message":{"content":"corrija o bug"}}\n' > "$tp_sem"
tp_work="$tpdir/work.jsonl"; echo '--dispatch-id ctx_abc123' > "$tp_work"
edit_confere() {
    local r=LIVRE
    printf '{"tool_name":"Edit","transcript_path":"%s","tool_input":{"file_path":"%s"}}' "$2" "$3" | bash "$HOOK" 2>/dev/null; [ $? = 2 ] && r=BLOQ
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
ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" edit_confere BLOQ "$tp_sem" "$repo/src/a.php" 'arquivo de produção sem faixa rápida pedida'
ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" edit_confere BLOQ "$tpdir/nao-existe.jsonl" "$repo/src/a.php" 'arquivo de produção sem transcript legível'
ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" edit_confere LIVRE "$tp_sem" "$repo/tests/DTest.php" 'teste livre sem faixa rápida'
ORCA_CLI_COMMAND= TERM_PROGRAM=zed PATH="$falso:$PATH" edit_confere LIVRE "$tp_sem" "$repo/src/d.php" 'produção sem faixa rápida liberada fora do Orca'
ORCA_CLI_COMMAND= TERM_PROGRAM=zed PATH="$falso:$PATH" edit_confere LIVRE "$tp_coord" "$repo/src/d.php" '4º arquivo liberado fora do Orca'
sub_confere() { # esperado agent_type descrição
    local r=LIVRE
    printf '{"tool_name":"Edit","agent_id":"a1","agent_type":"%s","transcript_path":"%s","tool_input":{"file_path":"%s"}}' "$2" "$tp_coord" "$repo/src/d.php" \
        | ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" bash "$HOOK" 2>/dev/null; [ $? = 2 ] && r=BLOQ
    if [ "$r" = "$1" ]; then ok "$1: $3"; else ruim "esperado $1, veio $r: $3"; fi
}
sub_confere LIVRE 'fluxo-orca:escritor' '4º arquivo liberado para o subagente escritor'
sub_confere BLOQ 'general-purpose' '4º arquivo bloqueado para outro subagente'
rm -rf "$falso" "$repo" "$tpdir"

[ "$falhas" = 0 ] && echo "tudo ok" || { echo "$falhas falha(s)"; exit 1; }
