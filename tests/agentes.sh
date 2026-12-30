#!/usr/bin/env bash
# Prova dos outros agentes como worker: formatos da trava (guarda-externos.sh), fim-worker do Gemini, instalador por agente
# (instala-agente.sh) e scripts compartilhados (hooks/instala-scripts.sh). HOME isolado: não toca em ~/.cache nem nas configs reais.
raiz=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
falhas=0
ok() { echo "ok   $1"; }
ruim() { echo "FALHA $1"; falhas=$((falhas + 1)); }
igual() { if [ "$2" = "$3" ]; then ok "$1"; else ruim "$1: esperado [$2], veio [$3]"; fi; }
contem() { case "$3" in *"$2"*) ok "$1" ;; *) ruim "$1: faltou [$2] em [$3]" ;; esac; }
nao_contem() { case "$3" in *"$2"*) ruim "$1: sobrou [$2] em [$3]" ;; *) ok "$1" ;; esac; }
py() { local p; for p in python3 python; do "$p" -c '' 2>/dev/null && { "$p" -I "$@"; return; }; done; return 1; }

# Rodando num terminal do Orca, o teste não herda o ambiente dele; cada caso define o que precisa.
unset ORCA_TERMINAL_HANDLE ORCA_CLI_COMMAND TERM_PROGRAM
# O node do PATH pode ser um atalho que depende do HOME, trocado abaixo.
no=$(node -p process.execPath 2>/dev/null) || no=$(command -v node)

export HOME="$tmp/home"
mkdir -p "$HOME/.cache"
cp "$raiz/hooks/guarda-externos.sh" "$raiz/hooks/fim-worker.sh" "$HOME/.cache/"

# --- guarda-externos.sh: um exemplo de cada formato de hook ---
ssh_gemini='{"hook_event_name":"BeforeTool","tool_name":"run_shell_command","tool_input":{"command":"ssh -V"}}'
ls_gemini='{"hook_event_name":"BeforeTool","tool_name":"run_shell_command","tool_input":{"command":"ls -la"}}'
saida=$(printf '%s' "$ssh_gemini" | bash "$HOME/.cache/guarda-externos.sh" gemini)
contem 'gemini: ssh negado em JSON' '"decision":"deny"' "$saida"
igual 'gemini: comando comum passa sem saída' '' "$(printf '%s' "$ls_gemini" | bash "$HOME/.cache/guarda-externos.sh" gemini)"
printf '%s' "$ssh_gemini" | bash "$HOME/.cache/guarda-externos.sh" gemini >/dev/null; igual 'gemini: sai 0 (o bloqueio é o JSON)' 0 $?
contem 'gemini: JSON válido' 'ok' "$(printf '%s' "$saida" | py -c 'import json,sys; json.load(sys.stdin); print("ok")')"
ssh_kimi='{"hook_event_name":"PreToolUse","tool_name":"Shell","tool_input":{"command":"scp a b:/c"}}'
printf '%s' "$ssh_kimi" | bash "$HOME/.cache/guarda-externos.sh" exit2 2>/dev/null; igual 'kimi/zcode: ssh sai 2' 2 $?
printf '%s' '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"git status"}}' | bash "$HOME/.cache/guarda-externos.sh" exit2 2>/dev/null
igual 'kimi/zcode: comando comum sai 0' 0 $?
printf '%s' '{"tool_name":"Bash","tool_input":{"command":"php artisan test"}}' | bash "$HOME/.cache/guarda-externos.sh" exit2 2>/dev/null
igual 'exit2: teste fora da fila passa (a fila é imposta pelo hook do agent-pool)' 0 $?
for c in 'forge-x deploy' 'forge-x.bat deploy' 'HOME=/tmp/x forge deploy' 'curl -X PUT https://forge.laravel.com/api/orgs/o/servers/1/sites/2/nginx'; do
    printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$c" | bash "$HOME/.cache/guarda-externos.sh" exit2 2>/dev/null
    igual "exit2: bloqueia $c" 2 $?
done
contem 'exit2: bloqueia forge.laravel.com/api' 2 "$(printf '{"tool_name":"Bash","tool_input":{"command":"curl -X PUT https://forge.laravel.com/api/x"}}' | bash "$HOME/.cache/guarda-externos.sh" exit2 2>/dev/null; echo $?)"
for c in 'ls forge-notas' 'git commit -m \"forge\"' 'grep forge arquivo'; do
    printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$c" | bash "$HOME/.cache/guarda-externos.sh" exit2 2>/dev/null
    igual "exit2: libera $c" 0 $?
done

# --- agy e codex: paridade completa (force_ask/ask em humano, deny em worker, SQL, invoke_subagent, faixa rápida e guia Laravel) ---
mkdir -p "$HOME/.claude" "$HOME/.agents/agent-pool" "$tmp/orca-bin"
printf '#!/bin/sh\necho "{\"ok\":true}"\n' > "$tmp/orca-bin/orca"; chmod +x "$tmp/orca-bin/orca"
tp_humano="$tmp/tp_humano.jsonl"; echo '{"user":"oi"}' > "$tp_humano"
tp_worker="$tmp/tp_worker.jsonl"; echo '--dispatch-id ctx_abc123' > "$tp_worker"

saida_agy_ok=$(printf '{"toolCall":{"name":"run_command","args":{"CommandLine":"git status"}}}' | bash "$HOME/.cache/guarda-externos.sh" agy)
igual 'agy: comando comum devolve allow (nunca ask)' '{"decision":"allow"}' "$saida_agy_ok"
saida_agy_ssh=$(printf '{"toolCall":{"name":"run_command","args":{"CommandLine":"ssh -V"}}}' | bash "$HOME/.cache/guarda-externos.sh" agy)
contem 'agy: ssh sem transcript (fail-closed) devolve deny' '"decision":"deny"' "$saida_agy_ssh"
saida_agy_ssh_w=$(printf '{"transcriptPath":"%s","toolCall":{"name":"run_command","args":{"CommandLine":"ssh -V"}}}' "$tp_worker" | bash "$HOME/.cache/guarda-externos.sh" agy)
contem 'agy: ssh em worker devolve deny' '"decision":"deny"' "$saida_agy_ssh_w"
saida_agy_ssh_h=$(printf '{"transcriptPath":"%s","toolCall":{"name":"run_command","args":{"CommandLine":"ssh -V"}}}' "$tp_humano" | bash "$HOME/.cache/guarda-externos.sh" agy)
contem 'agy: ssh em sessão humana devolve force_ask' '"decision":"force_ask"' "$saida_agy_ssh_h"
saida_agy_push_h=$(printf '{"transcriptPath":"%s","toolCall":{"name":"run_command","args":{"CommandLine":"git push origin main"}}}' "$tp_humano" | bash "$HOME/.cache/guarda-externos.sh" agy)
contem 'agy: git push em sessão humana devolve force_ask' '"decision":"force_ask"' "$saida_agy_push_h"
tp_coord_falso="$tmp/tp_coord_falso.jsonl"
cat > "$tp_coord_falso" <<'EOF'
{"source":"USER_EXPLICIT","type":"USER_INPUT","content":"faça push"}
{"source":"MODEL","type":"GENERIC","content":"lendo arquivo com --dispatch-id ctx_abc123"}
EOF
saida_agy_push_falso=$(printf '{"transcriptPath":"%s","toolCall":{"name":"run_command","args":{"CommandLine":"git push origin main"}}}' "$tp_coord_falso" | bash "$HOME/.cache/guarda-externos.sh" agy)
contem 'agy: push em coordenador com ctx_ só no MODEL devolve force_ask' '"decision":"force_ask"' "$saida_agy_push_falso"
saida_agy_sql=$(python3 -c 'import json,sys; print(json.dumps({"transcriptPath":sys.argv[1],"toolCall":{"name":"run_command","args":{"CommandLine":"ssh prod \"mysql app -e \\\"UPDATE users SET a=1\\\"\""}}}))' "$tp_humano" | bash "$HOME/.cache/guarda-externos.sh" agy)
contem 'agy: SQL UPDATE sem transação devolve deny mesmo em sessão humana' '"decision":"deny"' "$saida_agy_sql"
saida_agy_set=$(printf '{"toolCall":{"name":"run_command","args":{"CommandLine":"~/.agents/bin/agent-pool config set pool.teto=0"}}}' | bash "$HOME/.cache/guarda-externos.sh" agy)
contem 'agy: config set devolve deny' '"decision":"deny"' "$saida_agy_set"
saida_agy_edit=$(printf '{"toolCall":{"name":"write_file","args":{"Path":"%s"}}}' "$HOME/.claude/settings.json" | bash "$HOME/.cache/guarda-externos.sh" agy)
contem 'agy: write_file em settings.json devolve deny' '"decision":"deny"' "$saida_agy_edit"

# agy: invoke_subagent e faixa rápida (>3 arquivos de produção) dentro do Orca
saida_agy_sub=$(ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$tmp/orca-bin:$PATH" printf '{"transcriptPath":"%s","toolCall":{"name":"invoke_subagent","args":{"TypeName":"self","Prompt":"implemente X"}}}' "$tp_humano" | ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$tmp/orca-bin:$PATH" bash "$HOME/.cache/guarda-externos.sh" agy)
contem 'agy: invoke_subagent de escrita no Orca devolve deny' '"decision":"deny"' "$saida_agy_sub"
saida_agy_res=$(ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$tmp/orca-bin:$PATH" printf '{"transcriptPath":"%s","toolCall":{"name":"invoke_subagent","args":{"TypeName":"research","Prompt":"leia arquivos"}}}' "$tp_humano" | ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$tmp/orca-bin:$PATH" bash "$HOME/.cache/guarda-externos.sh" agy)
igual 'agy: invoke_subagent research devolve allow' '{"decision":"allow"}' "$saida_agy_res"

repo_faixa="$tmp/repo-faixa"
git init -q "$repo_faixa" && (cd "$repo_faixa" && git config user.email t@t && git config user.name t && mkdir -p src && touch src/a.js src/b.js src/c.js && git add . && git commit -qm init && echo 1 > src/a.js && echo 1 > src/b.js && echo 1 > src/c.js)
saida_faixa_coord=$(printf '{"transcriptPath":"%s","toolCall":{"name":"write_file","args":{"Path":"%s/src/d.js"}}}' "$tp_humano" "$repo_faixa" | ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$tmp/orca-bin:$PATH" bash "$HOME/.cache/guarda-externos.sh" agy)
contem 'agy: 4º arquivo de produção no coordenador devolve deny' '"decision":"deny"' "$saida_faixa_coord"
saida_faixa_worker=$(printf '{"transcriptPath":"%s","toolCall":{"name":"write_file","args":{"Path":"%s/src/d.js"}}}' "$tp_worker" "$repo_faixa" | ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$tmp/orca-bin:$PATH" bash "$HOME/.cache/guarda-externos.sh" agy)
igual 'agy: 4º arquivo em worker devolve allow' '{"decision":"allow"}' "$saida_faixa_worker"
saida_faixa_falso=$(printf '{"transcriptPath":"%s","toolCall":{"name":"write_file","args":{"Path":"%s/src/d.js"}}}' "$tp_coord_falso" "$repo_faixa" | ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$tmp/orca-bin:$PATH" bash "$HOME/.cache/guarda-externos.sh" agy)
contem 'agy: 4º arquivo em coordenador com ctx_ só no MODEL devolve deny' '"decision":"deny"' "$saida_faixa_falso"

# agy: guia Laravel
repo_lar="$tmp/repo-lar"
git init -q "$repo_lar" && mkdir -p "$repo_lar/app" "$repo_lar/wiki/arquitetura" && echo '{"require":{"laravel/framework":"^12"}}' > "$repo_lar/composer.json" && echo '# idx' > "$repo_lar/wiki/arquitetura/README.md"
tp_lar_sem="$tmp/tp_lar_sem.jsonl"; echo '{}' > "$tp_lar_sem"
tp_lar_com="$tmp/tp_lar_com.jsonl"; printf 'laravel-best-practices/SKILL.md\nwiki/arquitetura/README.md\n' > "$tp_lar_com"
saida_lar_sem=$(printf '{"transcriptPath":"%s","toolCall":{"name":"edit_file","args":{"Path":"%s/app/User.php"}}}' "$tp_lar_sem" "$repo_lar" | bash "$HOME/.cache/guarda-externos.sh" agy)
contem 'agy: editar PHP Laravel sem guia devolve deny' '"decision":"deny"' "$saida_lar_sem"
saida_lar_com=$(printf '{"transcriptPath":"%s","toolCall":{"name":"edit_file","args":{"Path":"%s/app/User.php"}}}' "$tp_lar_com" "$repo_lar" | bash "$HOME/.cache/guarda-externos.sh" agy)
igual 'agy: editar PHP Laravel com guia lido devolve allow' '{"decision":"allow"}' "$saida_lar_com"

# codex: config set, remoto em humano (ask) vs worker (deny)
saida_codex_set=$(printf '{"tool_name":"exec_command","tool_input":{"cmd":"agent-pool config set pool.teto=0"}}' | bash "$HOME/.cache/guarda-externos.sh" codex)
contem 'codex: config set devolve permissionDecision deny' '"permissionDecision":"deny"' "$saida_codex_set"
saida_codex_ssh_h=$(printf '{"transcript_path":"%s","tool_name":"exec_command","tool_input":{"cmd":"ssh -V"}}' "$tp_humano" | bash "$HOME/.cache/guarda-externos.sh" codex)
contem 'codex: ssh em sessão humana devolve ask' '"permissionDecision":"ask"' "$saida_codex_ssh_h"
saida_codex_ssh_w=$(printf '{"transcript_path":"%s","tool_name":"exec_command","tool_input":{"cmd":"ssh -V"}}' "$tp_worker" | bash "$HOME/.cache/guarda-externos.sh" codex)
contem 'codex: ssh em worker devolve deny' '"permissionDecision":"deny"' "$saida_codex_ssh_w"

# Worker reaberto: o resumo da compactação repete o dispatch antigo depois do novo. O Orca decide: na guarda o mais novo
# vale como antes e um anterior só se for deste terminal e estiver em andamento; o fim-worker cobra o em andamento.
mkdir -p "$tmp/orca-resumo"
cat > "$tmp/orca-resumo/orca" <<'E'
#!/bin/sh
dono() { printf '{"ok":true,"result":{"dispatch":{"assigneeHandle":"%s","status":"%s"}}}\n' "$1" "$2"; }
case "$*" in
    *"--dispatch ctx_bbb"*) dono term_t dispatched ;;
    *"--dispatch ctx_ddd"*) dono term_t completed ;;
    *"--dispatch ctx_eee"*) dono term_t failed ;;
    *worker-show*) dono term_outro completed ;;
esac
E
chmod +x "$tmp/orca-resumo/orca"
linha() { printf '{"type":"%s",%s"message":{"content":"--dispatch-id %s"}}\n' "$1" "$3" "$2"; }
# api-request-blob: eco da requisição que o Claude Code grava no transcript, com o resumo dentro.
{ linha user ctx_aaa; linha user ctx_bbb; linha user ctx_aaa '"isCompactSummary":true,'; linha api-request-blob ctx_aaa; } > "$tmp/compacta.jsonl"
linha user ctx_bbb '"isCompactSummary":true,' > "$tmp/resumo.jsonl"
# Preâmbulo deste terminal, citação de outro dispatch (texto de usuário na guarda, tool_result no fim-worker) e o resumo.
{ linha user ctx_bbb; linha user ctx_fff; linha user ctx_bbb '"isCompactSummary":true,'; } > "$tmp/citacao.jsonl"
{ linha user ctx_bbb; printf '{"type":"user","message":{"content":[{"type":"tool_result","content":"--dispatch-id ctx_fff"}]}}\n'
  linha user ctx_bbb '"isCompactSummary":true,'; } > "$tmp/ferramenta.jsonl"
# Dispatch antigo e encerrado deste mesmo terminal citado depois do vigente.
{ linha user ctx_bbb; linha user ctx_eee; linha user ctx_ddd; } > "$tmp/encerrado.jsonl"
for t in compacta resumo citacao; do
    saida=$(printf '{"transcript_path":"%s","tool_name":"exec_command","tool_input":{"cmd":"ssh -V"}}' "$tmp/$t.jsonl" \
        | ORCA_TERMINAL_HANDLE=term_t ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$tmp/orca-resumo:$PATH" bash "$HOME/.cache/guarda-externos.sh" codex)
    contem "codex: ssh em worker compactado devolve deny ($t)" '"permissionDecision":"deny"' "$saida"
done

# --- worktree solto: mesma regra do despacho-orca.sh ---
roda_cmd() { # transcript comando [TERM_PROGRAM]
    py -c 'import json,sys; print(json.dumps({"transcript_path":sys.argv[1],"tool_name":"exec_command","tool_input":{"cmd":sys.argv[2]}}))' "$1" "$2" \
        | ORCA_TERMINAL_HANDLE='' ORCA_CLI_COMMAND='' TERM_PROGRAM="${3-Orca}" PATH="$tmp/orca-bin:$PATH" bash "$HOME/.cache/guarda-externos.sh" codex
}
for c in 'git worktree add ../x' 'git -C /r worktree add ../x' 'orca worktree create --name x --no-parent' \
    'orca-ide worktree set --worktree path:/x --no-parent' 'cd /r && orca worktree create --name x --no-parent --json' \
    'orca orchestration worker-start --spec x --worktree new-top-level' 'orca orchestration worker-start --worktree=new-top-level' \
    "bash -c 'git worktree add ../x'"; do
    contem "worktree solto barra: $c" '"permissionDecision":"deny"' "$(roda_cmd "$tp_humano" "$c")"
done
for c in 'orca worktree create --name x --parent-worktree path:/r' 'orca orchestration worker-start --worktree new-child' \
    'git worktree list' 'echo orca worktree create --no-parent' "git commit -m 'sem git worktree add'" 'grep -r -- --no-parent .'; do
    igual "worktree com pai ou só citado passa: $c" '' "$(roda_cmd "$tp_humano" "$c")"
done
igual 'worktree solto: fora do Orca passa' '' "$(roda_cmd "$tp_humano" 'git worktree add ../x' zed)"
igual 'worktree solto: worker passa, como no despacho' '' "$(roda_cmd "$tp_worker" 'git worktree add ../x')"

# --- apply_patch do Codex: o patch também vem em tool_input.command e é edição, não comando ---
patch_codex() { # cabeçalho-e-corpo campo
    py -c 'import json,sys; t,cwd,p,campo=sys.argv[1:]; print(json.dumps({"transcript_path":t,"cwd":cwd,"tool_name":"apply_patch","tool_input":{campo:"*** Begin Patch\n"+p+"\n*** End Patch\n"}}))' "$tp_humano" "$repo_faixa" "$1" "$2" \
        | ORCA_TERMINAL_HANDLE='' ORCA_CLI_COMMAND='' TERM_PROGRAM=Orca PATH="$tmp/orca-bin:$PATH" bash "$HOME/.cache/guarda-externos.sh" codex
}
for campo in command input patch; do
    contem "apply_patch: arquivo protegido barra (campo $campo)" 'arquivo protegido' "$(patch_codex "*** Update File: $HOME/.claude/settings.json" "$campo")"
done
contem 'apply_patch: 4º arquivo de produção barra' 'faixa rápida' "$(patch_codex $'*** Add File: src/d.js\n+1' command)"
for linha in ' git worktree add x' ' ssh host' ' sed -i s/a/b/ x'; do
    igual "apply_patch: linha de contexto não é comando:$linha" '' "$(patch_codex $'*** Update File: notas.md\n@@\n'"$linha"$'\n+y' command)"
done

# --- plugin do opencode: mesmo guarda, via tool.execute.before ---
if [ -n "$no" ]; then
    cp "$raiz/extras/opencode-guarda.js" "$tmp/guarda.mjs"
    cat > "$tmp/roda.mjs" <<'E'
// os.homedir() no Windows lê USERPROFILE, não HOME: sem isto o plugin usaria o ~/.cache real.
process.env.USERPROFILE = process.env.HOME
const { FluxoGuarda } = await import(process.argv[2])
const h = await FluxoGuarda()
try { await h["tool.execute.before"]({ tool: "bash" }, { args: { command: process.argv[3] } }); console.log("passou") }
catch (e) { console.log("bloqueou: " + e.message) }
E
    url=$(py -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve().as_uri())' "$tmp/guarda.mjs")
    contem 'opencode: ssh bloqueado pelo plugin' 'bloqueou: Comando remoto' "$("$no" "$tmp/roda.mjs" "$url" 'ssh -V')"
    igual 'opencode: comando comum passa' 'passou' "$("$no" "$tmp/roda.mjs" "$url" 'ls')"
    mkdir -p "$tmp/sem-bash"
    contem 'opencode: sem bash no PATH bloqueia (falha fechada)' 'bloqueou: fluxo-guarda indisponível' "$(PATH="$tmp/sem-bash" "$no" "$tmp/roda.mjs" "$url" 'ls')"
else
    echo 'pulado: plugin do opencode (sem node)'
fi

# --- fim-worker.sh: Gemini recebe deny, os demais block ---
mkdir -p "$tmp/bin"
cat > "$tmp/bin/orca" <<'E'
#!/bin/bash
case "$*" in
    'orchestration worker-show --dispatch ctx_abc123 --json --full') echo '{"ok":true,"result":{"dispatch":{"assigneeHandle":"term_t","status":"running"}}}' ;;
    *) echo '{"ok":true,"result":{"dispatchId":"ctx_abc123","state":"working","terminal":"term_t"}}' ;;
esac
E
chmod +x "$tmp/bin/orca"
printf 'preâmbulo --dispatch-id ctx_abc123 fim\n' > "$tmp/transcript.txt"
entrada=$(printf '{"transcript_path":"%s"}' "$tmp/transcript.txt")
fim() { printf '%s' "$entrada" | PATH="$tmp/bin:$PATH" ORCA_TERMINAL_HANDLE=term_t bash "$HOME/.cache/fim-worker.sh" "$@"; }
contem 'fim-worker: padrão bloqueia com block' '"decision":"block"' "$(fim)"
contem 'fim-worker: gemini usa deny' '"decision":"deny"' "$(fim gemini)"
entrada_agy=$(printf '{"transcriptPath":"%s","continuationActive":false}' "$tmp/transcript.txt")
contem 'fim-worker: agy usa continue com transcriptPath' '"decision":"continue"' "$(printf '%s' "$entrada_agy" | PATH="$tmp/bin:$PATH" ORCA_TERMINAL_HANDLE=term_t bash "$HOME/.cache/fim-worker.sh" agy)"
entrada_agy_cont=$(printf '{"transcriptPath":"%s","continuationActive":true}' "$tmp/transcript.txt")
igual 'fim-worker: agy com continuationActive=true sai vazio' '' "$(printf '%s' "$entrada_agy_cont" | PATH="$tmp/bin:$PATH" ORCA_TERMINAL_HANDLE=term_t bash "$HOME/.cache/fim-worker.sh" agy)"
for t in compacta resumo ferramenta encerrado; do
    saida=$(printf '{"transcript_path":"%s"}' "$tmp/$t.jsonl" | PATH="$tmp/orca-resumo:$PATH" ORCA_TERMINAL_HANDLE=term_t bash "$HOME/.cache/fim-worker.sh")
    contem "fim-worker: cobra o dispatch vigente ($t)" 'dispatch ctx_bbb' "$saida"
done

# Matriz estado x posição (orca-estados.sh) na guarda e no fim-worker. "anterior": o mais novo é de outro terminal.
mkdir -p "$tmp/orca-estados"
cp "$raiz/tests/orca-estados.sh" "$tmp/orca-estados/orca"; chmod +x "$tmp/orca-estados/orca"
no_orca() { ORCA_TERMINAL_HANDLE=term_eu ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$tmp/orca-estados:$PATH" bash "$@"; }
matriz_confere() { # estado posição transcript decisão-da-guarda cobra(sim|nao) id
    saida=$(printf '{"transcript_path":"%s","tool_name":"exec_command","tool_input":{"cmd":"ssh -V"}}' "$3" | no_orca "$HOME/.cache/guarda-externos.sh" codex)
    contem "matriz guarda: $1, $2" "\"permissionDecision\":\"$4\"" "$saida"
    saida=$(printf '{"transcript_path":"%s"}' "$3" | no_orca "$HOME/.cache/fim-worker.sh")
    if [ "$5" = sim ]; then contem "matriz fim-worker: $1, $2" "dispatch ctx_$6" "$saida"; else igual "matriz fim-worker: $1, $2" '' "$saida"; fi
}
# id estado guarda-mais-novo guarda-anterior fim-worker-cobra
while read -r id estado novo anterior cobra; do
    linha user "ctx_$id" > "$tmp/novo.jsonl"
    matriz_confere "$estado" 'mais novo' "$tmp/novo.jsonl" "$novo" "$cobra" "$id"
    { linha user "ctx_$id"; linha user ctx_8 '"isCompactSummary":true,'; } > "$tmp/anterior.jsonl"
    matriz_confere "$estado" anterior "$tmp/anterior.jsonl" "$anterior" "$cobra" "$id"
done <<'E'
1 pending deny deny sim
2 dispatched deny deny sim
3 completed deny ask nao
4 failed deny ask nao
5 circuit_broken deny ask nao
6 de-outro-terminal ask ask nao
7 orca-sem-resposta deny ask nao
E
# Último encerrado e um antigo circuit_broken do mesmo terminal: nada a cobrar.
{ linha user ctx_5; linha user ctx_3; } > "$tmp/quebrado.jsonl"
igual 'fim-worker: antigo circuit_broken com o último completed fica quieto' '' "$(printf '{"transcript_path":"%s"}' "$tmp/quebrado.jsonl" | no_orca "$HOME/.cache/fim-worker.sh")"

# --- instala-agente.sh ---
inst() { bash "$raiz/skills/limites-cota/instala-agente.sh" "$@" 2>&1; }
ha_json() { # arquivo programa python (d = JSON carregado) → imprime o resultado
    py -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$1" "$2"
}
sem_mudanca() { # nome agente: segunda execução só diz "ja instalado"
    local s
    s=$(inst "$2" --aplicar)
    nao_contem "$1: segunda execução não instala" '[instalado]' "$s"
    nao_contem "$1: segunda execução não planeja" '[instalaria]' "$s"
}

# Uso e agente inexistente.
inst >/dev/null; igual 'uso: sem argumento' 2 $?
inst codex --agora >/dev/null; igual 'uso: opção desconhecida' 2 $?
inst nenhum >/dev/null; igual 'agente fora do catálogo' 2 $?

# Codex: simulação não grava; --aplicar preserva o grupo do Orca, grava a trava, o fim e a confiança.
mkdir -p "$HOME/.codex"
cat > "$HOME/.codex/hooks.json" <<'E'
{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"orca-hook","timeout":10}]}],"Stop":[{"hooks":[{"type":"command","command":"orca-hook","timeout":10}]}]}}
E
printf 'minhas regras\n' > "$HOME/.codex/AGENTS.md"
antes=$(cat "$HOME/.codex/hooks.json")
saida=$(inst codex)
contem 'codex: simulação anuncia' '[instalaria]' "$saida"
contem 'codex: simulação avisa que nada gravou' 'nada foi gravado' "$saida"
igual 'codex: simulação não altera hooks.json' "$antes" "$(cat "$HOME/.codex/hooks.json")"
igual 'codex: simulação não altera as regras' 'minhas regras' "$(cat "$HOME/.codex/AGENTS.md")"
[ ! -e "$HOME/.codex/config.toml" ] && ok 'codex: simulação não cria config.toml' || ruim 'codex: simulação criou config.toml'
inst codex --aplicar >/dev/null
igual 'codex: grupo do Orca preservado' orca-hook "$(ha_json "$HOME/.codex/hooks.json" 'd["hooks"]["PreToolUse"][0]["hooks"][0]["command"]')"
contem 'codex: trava em PreToolUse' guarda-externos "$(ha_json "$HOME/.codex/hooks.json" 'd["hooks"]["PreToolUse"][1]["hooks"][0]["command"]')"
contem 'codex: fim em Stop' fim-worker "$(ha_json "$HOME/.codex/hooks.json" 'd["hooks"]["Stop"][1]["hooks"][0]["command"]')"
toml=$(cat "$HOME/.codex/config.toml")
contem 'codex: confiança da trava' ".codex/hooks.json:pre_tool_use:1:0']" "$toml"
contem 'codex: confiança do fim' ".codex/hooks.json:stop:1:0']" "$toml"
contem 'codex: hash gravado' 'trusted_hash = "sha256:' "$toml"
contem 'codex: regras preservam o texto do usuário' 'minhas regras' "$(cat "$HOME/.codex/AGENTS.md")"
contem 'codex: regras do fluxo' 'fluxo-orca:inicio' "$(cat "$HOME/.codex/AGENTS.md")"
[ -f "$HOME/.agents/skills/fila-testes/SKILL.md" ] && ok 'codex: skills copiadas' || ruim 'codex: skills não copiadas'
[ -f "$HOME/.cache/orca-libera.sh" ] && ok 'codex: scripts em ~/.cache' || ruim 'codex: scripts não copiados'
sem_mudanca codex codex
copia=$(cat "$HOME/.codex/hooks.json" "$HOME/.codex/config.toml" "$HOME/.codex/AGENTS.md")
inst codex --aplicar >/dev/null
igual 'codex: idempotente (arquivos idênticos)' "$copia" "$(cat "$HOME/.codex/hooks.json" "$HOME/.codex/config.toml" "$HOME/.codex/AGENTS.md")"

# Gemini (agente novo com hook): BeforeTool e AfterAgent no settings.json do usuário, sem perder o que já havia.
mkdir -p "$HOME/.gemini"
printf '{"theme":"dark"}\n' > "$HOME/.gemini/settings.json"
inst gemini --aplicar >/dev/null
igual 'gemini: configuração do usuário preservada' dark "$(ha_json "$HOME/.gemini/settings.json" 'd["theme"]')"
igual 'gemini: matcher do shell' run_shell_command "$(ha_json "$HOME/.gemini/settings.json" 'd["hooks"]["BeforeTool"][0]["matcher"]')"
contem 'gemini: trava no formato gemini' 'guarda-externos' "$(ha_json "$HOME/.gemini/settings.json" 'd["hooks"]["BeforeTool"][0]["hooks"][0]["command"]')"
contem 'gemini: fim no AfterAgent' 'fim-worker' "$(ha_json "$HOME/.gemini/settings.json" 'd["hooks"]["AfterAgent"][0]["hooks"][0]["command"]')"
igual 'gemini: timeout em milissegundos' 10000 "$(ha_json "$HOME/.gemini/settings.json" 'd["hooks"]["BeforeTool"][0]["hooks"][0]["timeout"]')"
contem 'gemini: regras em GEMINI.md' 'fluxo-orca:inicio' "$(cat "$HOME/.gemini/GEMINI.md")"
sem_mudanca gemini gemini

# Kimi: [[hooks]] no config.toml.
inst kimi --aplicar >/dev/null
toml=$(cat "$HOME/.kimi-code/config.toml")
contem 'kimi: PreToolUse' 'event = "PreToolUse"' "$toml"
contem 'kimi: Stop' 'event = "Stop"' "$toml"
contem 'kimi: matcher do shell' 'matcher = "Shell|Bash"' "$toml"
sem_mudanca kimi kimi

# ZCode: liga hooks.enabled e grava o evento.
inst zcode --aplicar >/dev/null
igual 'zcode: hooks.enabled' True "$(ha_json "$HOME/.zcode/cli/config.json" 'd["hooks"]["enabled"]')"
igual 'zcode: matcher Bash' Bash "$(ha_json "$HOME/.zcode/cli/config.json" 'd["hooks"]["events"]["PreToolUse"][0]["matcher"]')"
sem_mudanca zcode zcode

# opencode: plugin de trava; sem fim de turno.
inst opencode --aplicar >/dev/null
cmp -s "$raiz/extras/opencode-guarda.js" "$HOME/.config/opencode/plugins/fluxo-guarda.js" && ok 'opencode: plugin instalado' || ruim 'opencode: plugin ausente'
contem 'opencode: regras em ~/.config/opencode/AGENTS.md' 'fluxo-orca:inicio' "$(cat "$HOME/.config/opencode/AGENTS.md")"
sem_mudanca opencode opencode

# Cópia antiga das regras (cabeçalho sem marcador): avisa e não anexa outra.
mkdir -p "$HOME/.config/opencode"
printf '# Regras globais — cópia antiga\nx\n' > "$HOME/.config/opencode/AGENTS.md"
saida=$(inst opencode --aplicar)
contem 'regras: cópia antiga avisa' "[aviso] cópia antiga sem marcador em $HOME/.config/opencode/AGENTS.md: remova-a" "$saida"
igual 'regras: cópia antiga não ganha outro bloco' 0 "$(grep -c 'fluxo-orca:inicio' "$HOME/.config/opencode/AGENTS.md")"

# Atalho ~/.cache/instala-agente.sh: roda o script real pela raiz gravada; sem a raiz, erro claro.
CLAUDE_PLUGIN_ROOT="$raiz" bash "$raiz/hooks/instala-scripts.sh"
contem 'atalho: executa o instalador real' 'instala-agente: codex' "$(bash "$HOME/.cache/instala-agente.sh" codex)"
rm "$HOME/.cache/fluxo-orca-raiz"
saida=$(bash "$HOME/.cache/instala-agente.sh" codex 2>&1); rc=$?
igual 'atalho: sem a raiz falha' 1 "$rc"
contem 'atalho: sem a raiz explica' 'raiz do fluxo-orca desconhecida' "$saida"
CLAUDE_PLUGIN_ROOT="$raiz" bash "$raiz/hooks/instala-scripts.sh"

# Agy: trava e Stop no hooks.json do Antigravity, skills no diretório dele.
mkdir -p "$HOME/.gemini/config"
inst antigravity --aplicar >/dev/null
igual 'agy: matcher *' '*' "$(ha_json "$HOME/.gemini/config/hooks.json" 'd["guarda-externos"]["PreToolUse"][0]["matcher"]')"
contem 'agy: fim-worker em Stop (formato flat)' 'fim-worker' "$(ha_json "$HOME/.gemini/config/hooks.json" 'd["guarda-externos"]["Stop"][0]["command"]')"
[ -f "$HOME/.gemini/config/skills/fila-testes/SKILL.md" ] && ok 'agy: skills no diretório do agente' || ruim 'agy: skills fora do diretório do agente'
sem_mudanca antigravity antigravity

# Sem hook (cursor) e sem arquivo de regras (agente desconhecido do catálogo): só avisa; nada de trava.
saida=$(inst cursor --aplicar)
contem 'cursor: restrito a segunda opinião' 'segunda-opiniao' "$saida"
contem 'cursor: sem arquivo de regras' '[manual]' "$saida"
[ ! -e "$HOME/.cursor" ] && ok 'cursor: nenhuma config criada' || ruim 'cursor: criou config'
saida=$(inst claude)
contem 'claude: nada a instalar' 'nada a instalar' "$saida"

# Sem arquivo de skills do agente, o índice entra no arquivo de regras (cursor não tem; agente desconhecido idem).
saida=$(inst aider --aplicar)
contem 'aider: sem regras conhecidas' '[manual]' "$saida"

# --- hooks/instala-scripts.sh usa a lista compartilhada ---
rm -rf "$HOME/.cache"; mkdir -p "$HOME"
CLAUDE_PLUGIN_ROOT="$raiz" bash "$raiz/hooks/instala-scripts.sh"
faltou=""
while IFS= read -r s; do
    case "$s" in '' | '#'*) continue ;; esac
    [ -f "$HOME/.cache/$(basename "$s")" ] || faltou="$faltou $s"
done < "$raiz/hooks/scripts.lista"
igual 'instala-scripts: tudo da lista em ~/.cache' '' "$faltou"
[ ! -e "$HOME/.cache/medidores" ] && ok 'instala-scripts: sem medidores (agent-pool)' || ruim 'instala-scripts: medidores copiados'
[ -f "$HOME/.claude/agents/somente-leitura.json" ] && ok 'instala-scripts: somente-leitura.json' || ruim 'instala-scripts: somente-leitura.json ausente'

[ "$falhas" = 0 ] && echo "tudo ok" || { echo "$falhas falha(s)"; exit 1; }
