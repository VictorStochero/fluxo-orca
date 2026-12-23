#!/bin/bash
# Matriz das travas de spec (worker-start) e de evidência (worker_done): despacho-orca.sh e guarda-externos.sh. Uso: bash tests/papel.sh
raiz=$(cd "$(dirname "$0")/.." && pwd)
DESPACHO="$raiz/hooks/despacho-orca.sh"; GUARDA="$raiz/hooks/guarda-externos.sh"
falhas=0; total=0
ok() { total=$((total + 1)); echo "ok    $1"; }
ruim() { total=$((total + 1)); falhas=$((falhas + 1)); echo "FALHA $1"; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
unset ORCA_TERMINAL_HANDLE ORCA_CLI_COMMAND

sec=$'## Comportamento final\nx\n## Fora do escopo\ny\n## Casos\n- a → b\n'
bom=$'Papel: escritor\n'"$sec"
printf '%s' "$bom" > "$tmp/bom.md"
printf 'faça X\n' > "$tmp/sem.md"
printf 'Papel: revisor\nolhe o diff\n' > "$tmp/rev.md"
printf 'Papel: escritor\r\nComportamento final:\r\nFora do escopo:\r\nCasos:\r\n' > "$tmp/crlf.md"
printf 'resumo\n\n## Evidência\n- caso → teste\n' > "$tmp/com.md"
printf 'resumo sem a seção\n' > "$tmp/nada.md"

# Orca falso: brief devolve o preâmbulo com o spec do dispatch; task-list devolve os specs das tasks.
mkdir "$tmp/bin"
cat > "$tmp/bin/orca" <<E
#!/usr/bin/env python3
import json, sys
specs = {"ctx_e": "Papel: escritor\nfaça", "ctx_f": "Papel: escritor\nfaça", "ctx_r": "Papel: revisor\nolhe", "ctx_s": "faça",
         "task_bom": "$(printf '%s' "$bom" | sed ':a;N;$!ba;s/\n/\\n/g')", "task_sem": "faça", "task_rev": "Papel: revisor"}
a = sys.argv[1:]
if a[:1] == ["status"]: sys.exit(0)
if a[:2] == ["orchestration", "brief"]:
    d = a[a.index("--dispatch") + 1]
    if d not in specs: sys.exit(1)
    print(json.dumps({"ok": True, "result": {"preamble": "Papel: revisor (texto do preâmbulo)\n=== TASK ===\n" + specs[d]}}))
elif a[:2] == ["orchestration", "task-list"]:
    print(json.dumps({"ok": True, "result": {"tasks": [{"id": k, "spec": v} for k, v in specs.items() if k.startswith("task_")]}}))
else:
    sys.exit(1)
E
chmod +x "$tmp/bin/orca"

jstr() { python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$1"; }
printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","input":{"skill":"delegacao"}}]}}\n' > "$tmp/coord.jsonl"
printf '{"type":"user","message":{"content":"orca orchestration send --type worker_done --dispatch-id ctx_e"}}\n' > "$tmp/worker.jsonl"
despacho() { # comando [transcript]: código de saída em rc, mensagem em msg
    msg=$(printf '{"tool_name":"Bash","cwd":%s,"transcript_path":"%s","tool_input":{"command":%s}}' "$(jstr "$tmp")" "${2:-$tmp/coord.jsonl}" "$(jstr "$1")" \
        | env HOME="$tmp" TERM_PROGRAM=Orca PATH="$tmp/bin:$PATH" bash "$DESPACHO" 2>&1); rc=$?
}
confere() { # esperado descrição comando [transcript] [trecho da mensagem]
    despacho "$3" "${4:-}"
    local r=LIVRE; [ $rc = 2 ] && r=BLOQ
    if [ "$r" = "$1" ] && { [ -z "${5:-}" ] || [[ $msg == *"$5"* ]]; }; then ok "$1: $2"; else ruim "esperado $1, veio $r: $2: $msg"; fi
}
ws='orca orchestration worker-start --agent claude --worktree new-child'

echo "== spec no worker-start"
confere LIVRE 'escritor completo' "$ws --spec-file $tmp/bom.md"
for s in 'Comportamento final' 'Fora do escopo' 'Casos'; do
    confere BLOQ "escritor sem $s" "$ws --spec '$(printf '%s' "$bom" | grep -v "## $s")'" '' "\"$s\""
done
confere BLOQ 'sem Papel' "$ws --spec-file $tmp/sem.md" '' 'Papel:'
confere BLOQ 'Papel desconhecido' "$ws --spec 'Papel: implementador'"
confere BLOQ 'modelo copiado sem escolher' "$ws --spec 'Papel: escritor|revisor'"
confere BLOQ 'Papel só no meio da frase' "$ws --spec 'defina o papel: escritor do texto'"
for p in revisor auditor verificador segunda-opiniao 'segunda opinião' consulta 'mecânico'; do
    confere LIVRE "Papel $p sem seções" "$ws --spec 'Papel: $p'"
done
confere LIVRE 'títulos sem #, caixa livre e negrito' "$ws --spec $'**PAPEL:** Escritor\n**Comportamento Final**\nFORA DO ESCOPO: nada\n1. Casos (matriz):\n'"
confere BLOQ "spec em \$'…' é conferido" "$ws --spec \$'Papel: escritor\nfaça'"
confere LIVRE 'spec em CRLF' "$ws --spec-file $tmp/crlf.md"
confere BLOQ 'seção só citada em frase' "$ws --spec $'Papel: escritor\ncubra o comportamento final, o que está fora do escopo e os casos'"
confere BLOQ '--spec= inline' "$ws --spec='faça X'"
confere BLOQ '--spec-file relativo ao cd' "cd $tmp && $ws --spec-file sem.md"
confere BLOQ '--spec-file com ~' "$ws --spec-file ~/sem.md"
confere BLOQ 'terminal pronto' "orca orchestration worker-start --terminal term_x --spec-file $tmp/sem.md"
confere BLOQ 'outro agente' "orca orchestration worker-start --agent codex --spec-file $tmp/sem.md"
confere BLOQ 'bash -c' "bash -c 'orca orchestration worker-start --spec x'"
confere BLOQ 'segundo worker-start da cadeia' "$ws --spec-file $tmp/rev.md && $ws --spec-file $tmp/sem.md"
confere BLOQ 'heredoc em --spec sem Papel' "$ws --spec \"\$(cat <<'EOF'"$'\nfaça X\nEOF\n)"'
confere LIVRE 'heredoc em --spec de revisor' "$ws --spec \"\$(cat <<'EOF'"$'\nPapel: revisor\nEOF\n)"'
confere BLOQ 'heredoc em --spec-file -' "$ws --spec-file - <<'EOF'"$'\nfaça X\nEOF'
confere LIVRE '--spec-file - por pipe (não dá para conferir)' "cat $tmp/sem.md | $ws --spec-file -"
confere LIVRE '--spec em variável' "$ws --spec \"\$SPEC\""
confere LIVRE '--spec-file inexistente' "$ws --spec-file $tmp/nao-existe.md"
confere LIVRE '--task com spec completo' "$ws --task task_bom"
confere BLOQ '--task com spec sem Papel' "$ws --task task_sem --run run_1"
confere LIVRE '--task de revisor' "$ws --task task_rev"
confere LIVRE '--task desconhecida' "$ws --task task_outra"
confere LIVRE '--help' 'orca orchestration worker-start --help'
confere LIVRE 'follow-up por send' "orca orchestration send --to dispatch:ctx_e --subject Correções --body 'arrume X'"
confere LIVRE 'sessão worker não é cobrada no spec' "$ws --spec x" "$tmp/worker.jsonl"
printf '{"type":"user","message":{"content":"oi"}}\n' > "$tmp/semskill.jsonl"
confere BLOQ 'sem a skill delegacao a cobrança é a da skill' "$ws --spec x" "$tmp/semskill.jsonl" 'skill fluxo-orca:delegacao'

echo "== evidência no worker_done"
feito='orca-ide orchestration send --from term_x --type worker_done --subject ok --task-id task_1 --dispatch-id ctx_e --outcome succeeded'
W="$tmp/worker.jsonl"
entrega() { # esperado descrição comando: cada caso começa sem bloqueios contados
    rm -rf "$tmp/.cache/fluxo-orca-evidencia"
    confere "$1" "despacho: $2" "$3" "$W"
    guarda "$1" "$2" "$3"
}
guarda() { # esperado descrição comando, no formato codex
    rm -rf "$tmp/.cache/fluxo-orca-evidencia"
    local s r=LIVRE
    s=$(printf '{"tool_name":"Bash","cwd":%s,"tool_input":{"command":%s}}' "$(jstr "$tmp")" "$(jstr "$3")" \
        | env HOME="$tmp" TERM_PROGRAM=Orca PATH="$tmp/bin:$PATH" bash "$GUARDA" codex 2>&1)
    [[ $s == *'"deny"'* ]] && r=BLOQ
    if [ "$r" = "$1" ]; then ok "$1: guarda: $2"; else ruim "esperado $1, veio $r: guarda: $2: $s"; fi
}
entrega BLOQ 'sem seção' "$feito --body 'feito, testado'"
entrega BLOQ 'sem corpo' "$feito"
entrega BLOQ 'evidência só na frase' "$feito --body 'a evidência está no commit'"
entrega LIVRE 'seção com #' "$feito --body $'resumo\n## Evidência\n- a → b'"
entrega LIVRE 'sem acento, plural, sem #' "$feito --body $'resumo\nEVIDENCIAS:\n- a → b'"
entrega LIVRE '"Evidência por item:"' "$feito --body 'resumo"$'\n'"Evidência por item:"$'\n'"- a'"
entrega LIVRE '--body-file com a seção' "$feito --body-file $tmp/com.md"
entrega LIVRE '--body-file relativo' "$feito --body-file com.md"
entrega BLOQ '--body-file sem a seção' "$feito --body-file $tmp/nada.md"
entrega BLOQ '--body-file inexistente' "$feito --body-file $tmp/nao-existe.md"
entrega BLOQ '--body de $(cat) não dá para conferir' "$feito --body \"\$(cat $tmp/com.md)\""
entrega LIVRE 'heredoc em --body' "$feito --body \"\$(cat <<'EOF'"$'\n## Evidência\n- a\nEOF\n)"'
entrega LIVRE 'heredoc em --body-file -' "$feito --body-file - <<'EOF'"$'\n## Evidência\n- a\nEOF'
entrega BLOQ '--type= e encadeado' "true && orca orchestration send --type=worker_done --dispatch-id=ctx_e --outcome=succeeded --body x"
entrega LIVRE '--outcome failed' "${feito/succeeded/failed} --body 'sem acesso'"
entrega LIVRE '--type status' "${feito/worker_done/status} --body x"
entrega LIVRE 'revisor' "${feito/ctx_e/ctx_r} --body x"
entrega LIVRE 'sem Papel no spec' "${feito/ctx_e/ctx_s} --body x"
entrega LIVRE 'brief sem resposta' "${feito/ctx_e/ctx_zz} --body x"
entrega LIVRE 'sem --dispatch-id' 'orca orchestration send --type worker_done --body x'

echo "== teto de bloqueios"
rm -rf "$tmp/.cache/fluxo-orca-evidencia"
for n in 1 2; do confere BLOQ "tentativa $n" "$feito --body x" "$W" 'Evidência'; done
confere LIVRE 'terceira tentativa passa' "$feito --body x" "$W"
confere BLOQ 'outro dispatch conta à parte' "${feito/ctx_e/ctx_f} --body x" "$W"
rm -rf "$tmp/.cache/fluxo-orca-evidencia"
confere BLOQ 'dentro de $( ) conta uma vez' "x=\$($feito --body x)" "$W"
confere BLOQ 'ainda é a segunda' "$feito --body x" "$W"

echo "== $total casos, $falhas falhas"
[ "$falhas" = 0 ]
