#!/usr/bin/env bash
# Prova do hooks/protege-config.sh:
# - Bloqueia (exit 2) Edit/Write e escrita via Bash em settings, agent-pool config/lançador, codex hooks/toml e agy hooks.
# - Bloqueia (exit 2) agent-pool config set e libera config get.
# - Impõe permissionDecision=ask em comandos remotos (ssh/scp/rsync/sftp/forge/git push/gh pr write).
raiz=$(cd "$(dirname "$0")/.." && pwd)
hook="$raiz/hooks/protege-config.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
falhas=0
ok() { echo "ok   $1"; }
ruim() { echo "FALHA $1"; falhas=$((falhas + 1)); }
igual() { if [ "$2" = "$3" ]; then ok "$1"; else ruim "$1: esperado [$2], veio [$3]"; fi; }

# Rodando num terminal do Orca, o teste não herda o ambiente dele; cada caso define o que precisa.
unset ORCA_TERMINAL_HANDLE ORCA_CLI_COMMAND TERM_PROGRAM

export HOME="$tmp/home"
export CLAUDE_CONFIG_DIR="$HOME/.claude-custom"
mkdir -p "$HOME/.claude" "$HOME/.claude-team" "$CLAUDE_CONFIG_DIR" "$HOME/.agents/agent-pool" "$HOME/.agents/bin" "$HOME/.codex" "$HOME/.gemini/config" "$HOME/repo/.claude"
echo '{}' > "$HOME/.claude/settings.json"
ln -s "$HOME/.claude/settings.json" "$HOME/link-settings.json" 2>/dev/null || true

run_hook() {
    printf '%s' "$1" | bash "$hook"
}

# 1. Edit/Write em arquivos protegidos -> exit 2
for alvo in \
    "$HOME/.claude/settings.json" \
    "$HOME/.claude/settings.local.json" \
    "$HOME/.claude-team/settings.json" \
    "$CLAUDE_CONFIG_DIR/settings.json" \
    "$HOME/.agents/agent-pool/config.json" \
    "$HOME/.agents/bin/agent-pool" \
    "$HOME/.codex/hooks.json" \
    "$HOME/.codex/config.toml" \
    "$HOME/.gemini/config/hooks.json" \
    "$HOME/.gemini/settings.json" \
    "~/.claude/settings.json"
do
    payload=$(printf '{"tool_name":"Edit","cwd":"%s","tool_input":{"file_path":"%s"}}' "$HOME/repo" "$alvo")
    run_hook "$payload" >/dev/null 2>&1
    igual "Edit bloqueado em $alvo" 2 $?
done

if [ -L "$HOME/link-settings.json" ]; then
    payload=$(printf '{"tool_name":"Write","cwd":"%s","tool_input":{"file_path":"%s"}}' "$HOME/repo" "$HOME/link-settings.json")
    run_hook "$payload" >/dev/null 2>&1
    igual "Write bloqueado via symlink" 2 $?
fi

# Edit/Write em arquivos de projeto ou /tmp -> exit 0
for livre in "$tmp/settings.json" "$HOME/repo/.claude/settings.json" "$HOME/repo/app/User.php"; do
    payload=$(printf '{"tool_name":"Write","cwd":"%s","tool_input":{"file_path":"%s"}}' "$HOME/repo" "$livre")
    out=$(run_hook "$payload" 2>/dev/null)
    igual "Write permitido em $livre (rc)" 0 $?
    igual "Write permitido em $livre (stdout vazio)" '' "$out"
done

# 2. Bash: agent-pool config set -> exit 2; config get -> exit 0
for cmd in \
    "agent-pool config set pool.teto=0" \
    "~/.agents/bin/agent-pool config set fila.vagas=8" \
    "agent-pool.cmd config set conta.a.ativo=sim" \
    "bash -c '~/.agents/bin/agent-pool config set pool.ram_min=0'"
do
    payload=$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","cwd":sys.argv[1],"tool_input":{"command":sys.argv[2]}}))' "$HOME/repo" "$cmd")
    run_hook "$payload" >/dev/null 2>&1
    igual "Bash bloqueia: $cmd" 2 $?
done

for cmd in "agent-pool config get" "~/.agents/bin/agent-pool config get pool.contas"; do
    payload=$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","cwd":sys.argv[1],"tool_input":{"command":sys.argv[2]}}))' "$HOME/repo" "$cmd")
    out=$(run_hook "$payload" 2>/dev/null)
    igual "Bash libera config get: $cmd" 0 $?
    igual "Bash config get sem ask: $cmd" '' "$out"
done

# 3. Bash: escrita em protegidos -> exit 2; leitura e /tmp -> exit 0
for cmd in \
    'echo "{}" > ~/.claude/settings.json' \
    'cat x | tee ~/.agents/agent-pool/config.json' \
    'rm ~/.agents/bin/agent-pool' \
    'mv /tmp/x ~/.codex/hooks.json' \
    'cp /tmp/x ~/.codex/config.toml' \
    'sed -i "s/a/b/" ~/.gemini/config/hooks.json' \
    "python3 -c \"open('~/.claude/settings.json', 'w').write('{}')\""
do
    payload=$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","cwd":sys.argv[1],"tool_input":{"command":sys.argv[2]}}))' "$HOME/repo" "$cmd")
    run_hook "$payload" >/dev/null 2>&1
    igual "Bash escrita bloqueada: $cmd" 2 $?
done

for cmd in \
    'cat ~/.claude/settings.json' \
    'grep ask ~/.claude/settings.json' \
    'cp ~/.claude/settings.json /tmp/bak.json' \
    "python3 -c \"import json; print(json.load(open('~/.claude/settings.json')))\"" \
    'echo "{}" > /tmp/settings.json'
do
    payload=$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","cwd":sys.argv[1],"tool_input":{"command":sys.argv[2]}}))' "$HOME/repo" "$cmd")
    out=$(run_hook "$payload" 2>/dev/null)
    igual "Bash leitura/livre (rc): $cmd" 0 $?
    igual "Bash leitura/livre (sem ask): $cmd" '' "$out"
done

# 4. Comandos remotos -> exit 0 + permissionDecision=ask
for cmd in \
    'ssh host ls' \
    'scp a host:/b' \
    'rsync -av a/ host:/b/' \
    'sftp host' \
    'forge deploy' \
    'forge-work deploy' \
    'curl -X PUT https://forge.laravel.com/api/orgs/o/servers/1' \
    'git push origin main' \
    'git -C /tmp/r push' \
    'gh pr create --title x --body y' \
    'gh pr edit 1 --title y' \
    'gh pr merge 1' \
    'gh pr close 1' \
    'gh pr comment 1 --body ok' \
    'gh pr review 1 --approve'
do
    payload=$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","cwd":sys.argv[1],"tool_input":{"command":sys.argv[2]}}))' "$HOME/repo" "$cmd")
    out=$(run_hook "$payload" 2>/dev/null)
    igual "Ask (rc 0): $cmd" 0 $?
    dec=$(printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["hookSpecificOutput"]["permissionDecision"])' 2>/dev/null || echo "INVALID")
    igual "Ask decision: $cmd" "ask" "$dec"
done

# 5. Comandos locais ou de leitura que citam palavras remotas -> exit 0 sem saída
for cmd in \
    'git status' \
    'git commit -m "ssh forge git push gh pr merge"' \
    'gh pr view 1' \
    'gh pr list' \
    'grep -rn "ssh" README.md' \
    $'gh pr list --body "$(cat <<\'EOF\'\nssh host\ngit push\nEOF\n)"'
do
    payload=$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","cwd":sys.argv[1],"tool_input":{"command":sys.argv[2]}}))' "$HOME/repo" "$cmd")
    out=$(run_hook "$payload" 2>/dev/null)
    igual "Livre sem ask (rc 0): $cmd" 0 $?
    igual "Livre sem ask (stdout vazio): $cmd" '' "$out"
done

# 6. Worker do Orca (transcript_path com --dispatch-id) -> bloqueio duro (exit 2) para remoto/push
tp_worker="$tmp/tp_worker.jsonl"
echo '--dispatch-id ctx_123abc' > "$tp_worker"
for cmd in 'ssh host ls' 'git push origin main' 'gh pr create --title x --body y'; do
    payload=$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","cwd":sys.argv[1],"transcript_path":sys.argv[2],"tool_input":{"command":sys.argv[3]}}))' "$HOME/repo" "$tp_worker" "$cmd")
    run_hook "$payload" >/dev/null 2>&1
    igual "Worker bloqueia remoto duro (rc 2): $cmd" 2 $?
done

# 7. Coordenador com --dispatch-id apenas em tool_result mantém ask (não confunde com worker)
tp_coord_tool="$tmp/tp_coord_tool.jsonl"
cat > "$tp_coord_tool" <<'EOF'
{"type":"user","message":{"content":[{"type":"tool_result","content":"exemplo --dispatch-id ctx_123abc"}]}}
EOF
payload=$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","cwd":sys.argv[1],"transcript_path":sys.argv[2],"tool_input":{"command":"git push origin main"}}))' "$HOME/repo" "$tp_coord_tool")
out=$(run_hook "$payload" 2>/dev/null)
igual "Coordenador com ctx_ em tool_result mantém ask (rc 0)" 0 $?
dec=$(printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["hookSpecificOutput"]["permissionDecision"])' 2>/dev/null || echo "INVALID")
igual "Coordenador com ctx_ em tool_result mantém decision ask" "ask" "$dec"

# 8. Worker reaberto: o resumo da compactação repete o dispatch antigo depois do novo. O Orca decide: o mais novo vale
# como antes; um anterior só se for deste terminal e estiver em andamento.
mkdir -p "$tmp/orca-bin"
cat > "$tmp/orca-bin/orca" <<'EOF'
#!/bin/sh
dono() { printf '{"ok":true,"result":{"dispatch":{"assigneeHandle":"%s","status":"dispatched"}}}\n' "$1"; }
case "$*" in
    *"--dispatch ctx_bbb"*) dono term_eu ;;
    *worker-show*) dono term_outro ;;
esac
EOF
chmod +x "$tmp/orca-bin/orca"
entrada() { printf '{"type":"user",%s"message":{"content":"--dispatch-id %s"}}\n' "$2" "$1"; }
{ entrada ctx_aaa; entrada ctx_bbb; entrada ctx_aaa '"isCompactSummary":true,'; } > "$tmp/compacta.jsonl"
entrada ctx_bbb '"isCompactSummary":true,' > "$tmp/resumo.jsonl"
entrada ctx_aaa '"isCompactSummary":true,' > "$tmp/resumo-outro.jsonl"
# Preâmbulo deste terminal, citação de outro dispatch em texto de usuário e o resumo.
{ entrada ctx_bbb; entrada ctx_fff; entrada ctx_bbb '"isCompactSummary":true,'; } > "$tmp/citacao.jsonl"
push_rc() { # esperado transcript descrição — 2: worker (deny); 0: sessão humana (ask)
    payload=$(printf '{"tool_name":"Bash","cwd":"%s","transcript_path":"%s","tool_input":{"command":"git push origin main"}}' "$HOME/repo" "$2")
    printf '%s' "$payload" | ORCA_TERMINAL_HANDLE=term_eu ORCA_CLI_COMMAND= TERM_PROGRAM=Orca PATH="$tmp/orca-bin:$PATH" bash "$hook" >/dev/null 2>&1
    igual "$3" "$1" $?
}
for caso in 'compacta 2' 'resumo 2' 'resumo-outro 0' 'citacao 2'; do
    push_rc "${caso#* }" "$tmp/${caso% *}.jsonl" "Compactação, ${caso% *} (rc)"
done

# Matriz estado x posição (orca-estados.sh). "anterior": o mais novo é de outro terminal, citado no resumo.
cp "$raiz/tests/orca-estados.sh" "$tmp/orca-bin/orca"
# id estado mais-novo anterior
while read -r id estado novo anterior; do
    entrada "ctx_$id" > "$tmp/novo.jsonl"
    push_rc "$novo" "$tmp/novo.jsonl" "matriz: $estado, mais novo (rc)"
    { entrada "ctx_$id"; entrada ctx_8 '"isCompactSummary":true,'; } > "$tmp/anterior.jsonl"
    push_rc "$anterior" "$tmp/anterior.jsonl" "matriz: $estado, anterior (rc)"
done <<'EOF'
1 pending 2 2
2 dispatched 2 2
3 completed 2 0
4 failed 2 0
5 circuit_broken 2 0
6 de-outro-terminal 0 0
7 orca-sem-resposta 2 0
EOF

[ "$falhas" = 0 ] && echo "tudo ok" || { echo "$falhas falha(s)"; exit 1; }
