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

jstr() { python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$1"; }
bash_confere() { # esperado descrição comando transcript; TOOL (Bash) e CWD opcionais
    local r=LIVRE
    printf '{"tool_name":"%s","cwd":%s,"transcript_path":"%s","tool_input":{"command":%s}}' "${TOOL:-Bash}" "$(jstr "${CWD:-$PWD}")" "${4:-}" "$(jstr "$3")" \
        | "${orca[@]}" bash "$HOOK" 2>/dev/null; [ $? = 2 ] && r=BLOQ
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
bash_confere BLOQ 'orca worktree create --no-parent' 'cd /x && orca worktree create --repo path:/x --name t --no-parent --json' "$tp2/skill.jsonl"
bash_confere BLOQ 'orca worktree set --no-parent' 'orca worktree set --worktree path:/x --no-parent' "$tp2/skill.jsonl"
bash_confere BLOQ 'worker-start --worktree new-top-level' "orca orchestration worker-start --spec 'Papel: revisor' --worktree new-top-level --name t" "$tp2/skill.jsonl"
bash_confere LIVRE 'worker-start --worktree new-child' "orca orchestration worker-start --spec 'Papel: revisor' --worktree new-child --name t" "$tp2/skill.jsonl"
bash_confere LIVRE 'orca worktree create com pai' 'orca worktree create --repo path:/x --name t --parent-worktree path:/x' "$tp2/sem.jsonl"
bash_confere LIVRE 'texto que só cita --no-parent (echo)' 'echo orca worktree create --no-parent' "$tp2/sem.jsonl"
r=LIVRE; printf '{"tool_name":"Bash","transcript_path":"%s","tool_input":{"command":"git worktree add ../wt"}}' "$tp2/sem.jsonl" | ORCA_CLI_COMMAND= TERM_PROGRAM=zed PATH="$falso:$PATH" bash "$HOOK" 2>/dev/null; [ $? = 2 ] && r=BLOQ
[ "$r" = LIVRE ] && ok 'LIVRE: git worktree add fora do Orca' || ruim 'git worktree add barrado fora do Orca'

# Rodada 1 da revisão: pedido do dono só vale afirmado, digitado ou pelo AskUserQuestion; harness não conta.
escr='{"subagent_type":"fluxo-orca:escritor","prompt":"faça X"}'
faixa_caso() { # esperado descrição arquivo-jsonl (já gravado)
    agente "$1" "$2" "$escr" "$3"
}
n=0
texto_caso() { # esperado descrição texto-do-dono
    n=$((n + 1)); user "$(jstr "$3")" > "$tp2/t$n.jsonl"; faixa_caso "$1" "$2" "$tp2/t$n.jsonl"
}
texto_caso BLOQ 'task-notification citando faixa rápida' $'<task-notification>\n<result>a skill delegacao diz que faixa rápida é até 3 arquivos</result>\n</task-notification>'
texto_caso BLOQ 'task-notification sem fechamento' '<task-notification> resultado: faixa rápida'
texto_caso BLOQ 'saída de comando local citando faixa rápida' '<local-command-stdout>faixa rápida</local-command-stdout>'
# Pedido = trecho (entre vírgulas ou pontos) com "faixa rápida" e sem nenhuma negação.
for c in 'faça na faixa rápida' 'pode ir de faixa rapida' 'vai de faixa rápida, não precisa de board' 'não precisa de board, faça na faixa rápida' \
    'não precisa de board. Faça na faixa rápida' $'corrige o botão\nfaixa rápida' 'Faixa rápida!'; do
    texto_caso LIVRE "pedido: $c" "$c"
done
for c in 'não use faixa rápida' 'nao quero que você use faixa rapida' 'sem faixa rápida' 'nada de faixa rápida aqui' 'nunca vá de faixa rápida nisso' \
    'evite a faixa rápida' 'melhor evitar faixa rápida' 'jamais faixa rápida nessa tarefa' 'faixa rápida não, use worker' 'Faixa rápida: não' 'faixa rápida? não' \
    'faixa rápida não agora' 'faixa rápida nunca mais' 'faixa rápida não use worker' 'vai de faixa rápida não precisa de board' 'FAIXA RÁPIDA NÃO' \
    'faixa rápida _não_' $'na\u0303o use faixa rápida' 'faixa rápida, não' 'Faixa rápida. Não.' 'faixa rápida, não agora' 'faixa rápida, nunca mais' \
    'faixa rápida, sem isso' $'faixa rápida...\n\nnão' 'nem faixa rápida' 'nenhuma faixa rápida' 'faixa rápida proibida' 'dispenso faixa rápida' \
    $'Não usar:\n- faixa rápida' $'Proibido:\n\n- faixa rápida' $'não use\nfaixa rápida' 'não use nesta tarefa; faixa rápida' 'não use faixa rápida!' \
    'sem board; faixa rápida' $'não abra PR\nfaixa rápida'; do
    texto_caso BLOQ "negação: $c" "$c"
done
ask_tu='{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_ask","name":"AskUserQuestion","input":{}}]}}'
outro_tu='{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_bash","name":"Bash","input":{}}]}}'
res() { printf '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"%s","content":%s}]}%s}\n' "$1" "$(jstr "$2")" "${3:-}"; }
{ echo "$ask_tu"; res toolu_ask 'User has answered your questions: "Como seguir?"="Faixa rápida (Recomendado)". You can now continue.'; } > "$tp2/ask-sim.jsonl"
faixa_caso LIVRE 'AskUserQuestion respondido com faixa rápida' "$tp2/ask-sim.jsonl"
{ echo "$ask_tu"; res toolu_ask 'x' ',"toolUseResult":{"answers":{"Como seguir?":"Faixa rápida"}}'; } > "$tp2/ask-tur.jsonl"
faixa_caso LIVRE 'AskUserQuestion com toolUseResult.answers' "$tp2/ask-tur.jsonl"
{ echo "$ask_tu"; res toolu_ask 'User has answered your questions: "Faixa rápida ou worker?"="Worker do Orca". You can now continue.'; } > "$tp2/ask-nao.jsonl"
faixa_caso BLOQ 'AskUserQuestion: faixa rápida só na pergunta, resposta worker' "$tp2/ask-nao.jsonl"
{ echo "$ask_tu"; res toolu_ask 'User has answered your questions: "Como seguir?"="Não usar faixa rápida". You can now continue.'; } > "$tp2/ask-neg.jsonl"
faixa_caso BLOQ 'AskUserQuestion respondido com negação' "$tp2/ask-neg.jsonl"
{ echo "$outro_tu"; res toolu_bash '"Como seguir?"="Faixa rápida"'; } > "$tp2/outro.jsonl"
faixa_caso BLOQ 'tool_result de outra ferramenta com faixa rápida' "$tp2/outro.jsonl"
user '"--dispatch-id ctx_abc123"' > "$tp2/worker.jsonl"
agente LIVRE 'worker do Orca isento na Agent tool (general-purpose)' '{"subagent_type":"general-purpose","prompt":"implemente X"}' "$tp2/worker.jsonl"
agente BLOQ 'auditor da auditoria-pre-subida segue bloqueado' '{"subagent_type":"auditoria-pre-subida:auditor","prompt":"audite"}' "$tp2/sem.jsonl"

# Variantes de despacho e worktree em qualquer posição do comando.
for c in 'git -c k=v worktree add ../x' 'git --git-dir=.git worktree add ../x' 'env git worktree add ../x' '/usr/bin/git worktree add ../x' \
    'bash -c "git worktree add ../x"' 'if true; then git worktree add ../x; fi' $'bash <<EOF\ngit worktree add ../x\nEOF'; do
    bash_confere BLOQ "worktree: $c" "$c" "$tp2/skill.jsonl"
done
for c in "env orca orchestration worker-start --spec 'Papel: revisor'" "bash -c \"orca orchestration worker-start --spec 'Papel: revisor'\"" 'sh ~/.cache/orca-libera.sh --cria --worktree path:/x' \
    "\"\$ORCA_CLI_COMMAND\" orchestration worker-start --spec 'Papel: revisor'" 'orca terminal create --worktree path:/x --command "claude --agent fluxo-orca:escritor"' \
    "orca terminal create --command 'codex --model x'" 'orca terminal create --command=agy'; do
    bash_confere BLOQ "despacho sem skill: $c" "$c" "$tp2/sem.jsonl"
    bash_confere LIVRE "despacho com skill: $c" "$c" "$tp2/skill.jsonl"
done
for c in 'echo "git worktree add ../x"' "printf 'orca orchestration worker-start'" 'git commit -m "git worktree add bloqueado"' \
    $'git commit -F - <<EOF\ngit worktree add e orchestration worker-start\nEOF' 'orca terminal create --command "htop"'; do
    bash_confere LIVRE "só cita: $c" "$c" "$tp2/sem.jsonl"
done
TOOL=PowerShell bash_confere BLOQ 'PowerShell: worker-start sem skill' "$ws" "$tp2/sem.jsonl"
TOOL=PowerShell bash_confere BLOQ 'PowerShell: git worktree add' 'git worktree add ../x' "$tp2/skill.jsonl"

# Bash/PowerShell que grava em arquivo de produção: mesma regra do Edit (faixa rápida pedida, até 3 arquivos).
wrepo=$(mktemp -d "$raiz/tests/.despacho.XXXXXX")  # fora de /tmp, que é livre por regra
trap 'rm -rf "$wrepo"' EXIT
git init -q "$wrepo" && (cd "$wrepo" && git config user.email t@t && git config user.name t && mkdir -p src tests && touch src/a.php src/b.php src/c.php && git add . && git commit -qm init)
for c in $'cat > src/a.php <<EOF\n<?php echo 1;\nEOF' 'echo x >> src/a.php' 'printf x | tee src/b.php' 'cp /etc/hostname src/b.php' 'mv x.txt src/c.php' \
    'install -m644 f src/x.php' 'git apply p.diff' 'patch -p1 < p.diff' 'dd if=/dev/zero of=src/a.php count=1' 'cd src && echo x > a.php' \
    'bash -c "echo x > src/a.php"' "echo x > \"$wrepo/src/a.php\"" 'echo x &> src/a.php'; do
    CWD=$wrepo bash_confere BLOQ "grava produção sem faixa: $c" "$c" "$tp2/sem.jsonl"
done
CWD=$wrepo bash_confere BLOQ 'grava produção sem transcript legível' 'echo x > src/a.php' "$tp2/nao-existe.jsonl"
CWD=$wrepo TOOL=PowerShell bash_confere BLOQ 'PowerShell: Set-Content em produção' 'Set-Content -Path src/a.php -Value x' "$tp2/sem.jsonl"
CWD=$wrepo TOOL=PowerShell bash_confere BLOQ 'PowerShell: redirecionamento em produção' 'echo x > src/a.php' "$tp2/sem.jsonl"
for c in 'echo x > /tmp/a' 'echo x > ~/.cache/handoff/x/spec.md' '> ~/.cache/handoff/x/spec.md' 'git status > /dev/null' 'ls 2>&1 >/dev/null' \
    'echo x > tests/a.php' 'echo x > README.md' 'git commit -m "a > src/a.php"' $'git commit -F - <<EOF\nfoo > src/a.php\nEOF' 'git apply --check p.diff' \
    'cat src/a.php' 'php -r "echo 1;" > /tmp/saida'; do
    CWD=$wrepo bash_confere LIVRE "não grava produção: $c" "$c" "$tp2/sem.jsonl"
done
CWD=$tp2 bash_confere LIVRE 'grava fora de repo git' 'echo x > a.php' "$tp2/sem.jsonl"

{ echo "$ask_tu"; res toolu_ask 'User has answered your questions: "Como seguir?"="Faixa rápida não". You can now continue.'; } > "$tp2/ask-pos.jsonl"
faixa_caso BLOQ 'AskUserQuestion: faixa rápida não' "$tp2/ask-pos.jsonl"
# << entre aspas não abre heredoc; substituição por crase e $( ) é analisada.
bash_confere BLOQ 'echo "<<X" e git worktree add na linha seguinte' $'echo "<<X"\ngit worktree add ../w\nX' "$tp2/skill.jsonl"
bash_confere BLOQ 'echo "<<X" e worker-start na linha seguinte' $'echo "<<X"\norca orchestration worker-start --spec x' "$tp2/sem.jsonl"
bash_confere BLOQ 'eval com git worktree add' 'eval "git worktree add ../w"' "$tp2/skill.jsonl"
bash_confere BLOQ 'heredoc sem terminador: resto analisado' $'cat <<X\ngit worktree add ../w' "$tp2/skill.jsonl"
bash_confere LIVRE 'commit com $(cat <<EOF) citando comandos' $'git commit -m "$(cat <<\'EOF\'\n- git worktree add e cp x src/a.php\nEOF\n)"' "$tp2/sem.jsonl"
bash_confere LIVRE 'terminal create com claude /usage' 'orca terminal create --command "claude /usage"' "$tp2/sem.jsonl"
bash_confere BLOQ 'terminal create com claude /usage e outro agente' 'orca terminal create --command "claude /usage; claude --agent x"' "$tp2/sem.jsonl"
for c in 'rm src/a.php' 'rm -rf src' 'truncate -s 0 src/a.php' 'ln -sf /etc/hostname src/a.php' 'ln -s x src/novo.php' 'rsync -a /tmp/x/ src/' \
    "python3 -c \"open('src/a.php','w').write('x')\"" "python -c \"open('src/b.php', mode='a')\"" "python3 -c \"from pathlib import Path; Path('src/c.php').write_text('x')\"" \
    'echo `cp x src/a.php`' 'echo "$(cp x src/a.php)"' 'x=$(rm src/a.php)' $'cat <<EOF\n$(rm src/a.php)\nEOF'; do
    CWD=$wrepo bash_confere BLOQ "grava/apaga produção sem faixa: $c" "$c" "$tp2/sem.jsonl"
done
for c in 'git diff > revisao.diff' '~/.agents/bin/agent-pool test -- bash tests/despacho.sh > saida.log 2>&1' 'git log > hist.out' 'git format-patch -1 --stdout > x.patch' \
    'rm saida.log' "python3 -c \"open('/tmp/x','w')\"" "python3 -c \"print(open('src/a.php').read())\"" $'cat <<\'EOF\'\n$(rm src/a.php)\nEOF' "echo '\$(rm src/a.php)'"; do
    CWD=$wrepo bash_confere LIVRE "não grava produção: $c" "$c" "$tp2/sem.jsonl"
done
(cd "$wrepo" && echo a > conf.yml && git add conf.yml && git commit -qm conf)
CWD=$wrepo bash_confere BLOQ 'config versionada conta como produção' 'echo x > conf.yml' "$tp2/sem.jsonl"
for c in 'echo x > config/novo.yml' 'echo {} > novo.json' 'echo x > .env' 'echo x > phpstan.neon'; do
    CWD=$wrepo bash_confere BLOQ "config nova (não versionada) conta como produção: $c" "$c" "$tp2/sem.jsonl"
done
CWD=$wrepo bash_confere LIVRE 'artefato não versionado (.out) fica livre' 'echo x > nova.out' "$tp2/sem.jsonl"
# Erro interno do Python bloqueia no Orca (Bash e Edit); worker e fora do Orca seguem livres.
erro_caso() { # esperado descrição json [TERM_PROGRAM]
    local r=LIVRE; printf '%s' "$3" | env ORCA_CLI_COMMAND= TERM_PROGRAM="${4:-Orca}" PATH="$falso:$PATH" bash "$HOOK" 2>/dev/null; [ $? = 2 ] && r=BLOQ
    if [ "$r" = "$1" ]; then ok "$1: $2"; else ruim "esperado $1, veio $r: $2"; fi
}
nul='{"tool_name":"Bash","cwd":"%s","transcript_path":"%s","tool_input":{"command":"echo x > src/a\\u0000.php"}}'
erro_caso BLOQ 'NUL no caminho (Bash)' "$(printf "$nul" "$wrepo" "$tp2/sem.jsonl")"
erro_caso LIVRE 'NUL no caminho fora do Orca' "$(printf "$nul" "$wrepo" "$tp2/sem.jsonl")" zed
erro_caso LIVRE 'NUL no caminho em worker' "$(printf "$nul" "$wrepo" "$tp2/worker.jsonl")"
erro_caso BLOQ 'JSON inesperado: cwd numérico (Bash)' "{\"tool_name\":\"Bash\",\"cwd\":5,\"transcript_path\":\"$tp2/sem.jsonl\",\"tool_input\":{\"command\":\"echo x > src/a.php\"}}"
erro_caso BLOQ 'JSON inesperado: cwd numérico (Edit)' "{\"tool_name\":\"Edit\",\"cwd\":5,\"transcript_path\":\"$tp2/sem.jsonl\",\"tool_input\":{\"file_path\":\"src/a.php\"}}"
erro_caso BLOQ 'NUL no caminho (Write)' "{\"tool_name\":\"Write\",\"transcript_path\":\"$tp2/sem.jsonl\",\"tool_input\":{\"file_path\":\"$wrepo/src/a\\u0000.php\"}}"
printf "$nul" "$wrepo" "$tp2/sem.jsonl" | "${orca[@]}" bash "$HOOK" 2>&1 >/dev/null | grep -q '^Hook despacho-orca não conseguiu verificar a chamada (.*Não reformule' \
    && ok 'mensagem de erro interno com anti-contorno' || ruim 'mensagem de erro interno ausente'
lento=$(mktemp -d); printf '#!/bin/sh\nexec sleep 5\n' > "$lento/git"; chmod +x "$lento/git"
r=LIVRE; printf '{"tool_name":"Bash","cwd":"%s","transcript_path":"%s","tool_input":{"command":"echo x > src/z.cfg"}}' "$wrepo" "$tp2/sem.jsonl" \
    | ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$lento:$falso:$PATH" bash "$HOOK" 2>/dev/null; [ $? = 2 ] && r=BLOQ
[ "$r" = BLOQ ] && ok 'BLOQ: timeout do git' || ruim 'timeout do git liberou'
rm -rf "$lento"
CWD=$wrepo bash_confere LIVRE 'grava produção com faixa rápida (1º arquivo)' 'echo x > src/a.php' "$tp2/faixa.jsonl"
(cd "$wrepo" && echo 1 > src/a.php && echo 1 > src/b.php && echo 1 > src/c.php)
CWD=$wrepo bash_confere LIVRE 'com faixa: regravar um dos 3 já alterados' 'echo x > src/a.php' "$tp2/faixa.jsonl"
CWD=$wrepo bash_confere BLOQ 'com faixa: 4º arquivo de produção por Bash' 'echo x > src/d.php' "$tp2/faixa.jsonl"
CWD=$wrepo bash_confere BLOQ 'com faixa: git apply com 3 já alterados' 'git apply p.diff' "$tp2/faixa.jsonl"
CWD=$wrepo bash_confere LIVRE 'worker grava produção por Bash' 'echo x > src/d.php' "$tp2/worker.jsonl"
r=LIVRE; printf '{"tool_name":"Bash","cwd":"%s","transcript_path":"%s","tool_input":{"command":"echo x > src/d.php"}}' "$wrepo" "$tp2/sem.jsonl" | ORCA_CLI_COMMAND= TERM_PROGRAM=zed PATH="$falso:$PATH" bash "$HOOK" 2>/dev/null; [ $? = 2 ] && r=BLOQ
[ "$r" = LIVRE ] && ok 'LIVRE: Bash grava produção fora do Orca' || ruim 'Bash grava produção barrado fora do Orca'

# Sem python3 no PATH: cada ramo mantém o comportamento anterior (filtro por palavras; Edit, escritor e despacho livres).
nopy=$(mktemp -d)
for b in bash cat grep sed head env git; do ln -s "$(command -v "$b")" "$nopy/$b"; done
cp "$falso/orca" "$nopy/orca"
semp() { # esperado descrição json
    local r=LIVRE; printf '%s' "$3" | ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$nopy" "$nopy/bash" "$HOOK" 2>/dev/null; [ $? = 2 ] && r=BLOQ
    if [ "$r" = "$1" ]; then ok "$1: sem python3: $2"; else ruim "esperado $1, veio $r: sem python3: $2"; fi
}
semp LIVRE 'general-purpose sem palavra-chave' '{"tool_name":"Agent","tool_input":{"subagent_type":"general-purpose","prompt":"faça X"}}'
semp BLOQ 'general-purpose com palavra-chave' '{"tool_name":"Agent","tool_input":{"subagent_type":"general-purpose","prompt":"implemente X"}}'
semp LIVRE 'escritor' '{"tool_name":"Agent","tool_input":{"subagent_type":"fluxo-orca:escritor","prompt":"faça X"}}'
semp BLOQ 'Fable' '{"tool_name":"Agent","tool_input":{"subagent_type":"Plan","model":"fable","prompt":"X"}}'
semp LIVRE 'Edit de produção' "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$wrepo/src/d.php\"}}"
semp LIVRE 'worker-start' '{"tool_name":"Bash","tool_input":{"command":"orca orchestration worker-start --spec x"}}'
rm -rf "$nopy" "$tp2"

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

# Worker reaberto: o resumo da compactação repete o dispatch antigo depois do novo. O Orca decide: o mais novo vale como
# antes; um anterior só se for deste terminal e estiver em andamento.
cat > "$falso/orca" <<'EOF'
#!/bin/sh
dono() { printf '{"ok":true,"result":{"dispatch":{"assigneeHandle":"%s","status":"dispatched"}}}\n' "$1"; }
case "$*" in
    *"--dispatch ctx_bbb"*) dono term_eu ;;
    *"--dispatch ctx_ccc"*) exit 1 ;;
    *"--dispatch ctx_e"*) exec sleep 1 ;;
    *worker-show*) dono term_outro ;;
esac
EOF
entrada() { printf '{"type":"user",%s"message":{"content":"--dispatch-id %s"}}\n' "$2" "$1"; }
{ entrada ctx_aaa; entrada ctx_bbb; entrada ctx_aaa '"isCompactSummary":true,'; } > "$tpdir/compacta.jsonl"
entrada ctx_bbb '"isCompactSummary":true,' > "$tpdir/resumo.jsonl"
entrada ctx_aaa '"isCompactSummary":true,' > "$tpdir/resumo-outro.jsonl"
resumo_confere() { # esperado transcript descrição
    ORCA_TERMINAL_HANDLE=term_eu ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$falso:$PATH" edit_confere "$1" "$tpdir/$2" "$repo/src/d.php" "$3"
}
resumo_confere LIVRE compacta.jsonl 'worker reaberto: resumo com dispatch antigo não vale sobre o novo'
resumo_confere LIVRE resumo.jsonl 'só o resumo, com o dispatch deste terminal'
resumo_confere BLOQ resumo-outro.jsonl 'só o resumo, com dispatch de outro terminal'
{ entrada ctx_bbb; entrada ctx_fff; entrada ctx_bbb '"isCompactSummary":true,'; } > "$tpdir/citacao.jsonl"
resumo_confere LIVRE citacao.jsonl 'preâmbulo, citação de outro dispatch e resumo'
{ entrada ctx_ccc; entrada ctx_aaa; } > "$tpdir/mudo.jsonl"
resumo_confere BLOQ mudo.jsonl 'anterior sem resposta do Orca não libera: só dono confirmado'
# Orca lento nos anteriores: a busca tem prazo, porque hook que estoura o timeout libera a chamada.
{ for i in 1 2 3 4 5 6 7 8; do entrada "ctx_e$i"; done; entrada ctx_aaa; } > "$tpdir/lento.jsonl"
SECONDS=0
resumo_confere BLOQ lento.jsonl 'muitos anteriores lentos'
[ "$SECONDS" -lt 7 ] && ok "busca nos anteriores com prazo (${SECONDS}s)" || ruim "busca nos anteriores sem prazo (${SECONDS}s)"

# Matriz estado x posição (orca-estados.sh). "anterior": o mais novo é de outro terminal, citado no resumo.
cp "$raiz/tests/orca-estados.sh" "$falso/orca"
# id estado mais-novo anterior
while read -r id estado novo anterior; do
    entrada "ctx_$id" > "$tpdir/novo.jsonl"
    resumo_confere "$novo" novo.jsonl "matriz: $estado, mais novo"
    { entrada "ctx_$id"; entrada ctx_8 '"isCompactSummary":true,'; } > "$tpdir/anterior.jsonl"
    resumo_confere "$anterior" anterior.jsonl "matriz: $estado, anterior"
done <<'EOF'
1 pending LIVRE LIVRE
2 dispatched LIVRE LIVRE
3 completed LIVRE BLOQ
4 failed LIVRE BLOQ
5 circuit_broken LIVRE BLOQ
6 de-outro-terminal BLOQ BLOQ
7 orca-sem-resposta LIVRE BLOQ
EOF
rm -rf "$falso" "$repo" "$tpdir"

[ "$falhas" = 0 ] && echo "tudo ok" || { echo "$falhas falha(s)"; exit 1; }
