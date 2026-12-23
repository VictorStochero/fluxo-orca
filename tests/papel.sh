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
printf 'faça Y\n' > "$tmp/outro.md"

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
    msg=$(printf '{"tool_name":"%s","cwd":%s,"transcript_path":"%s","tool_input":{"command":%s}}' "${TOOL:-Bash}" "$(jstr "$tmp")" "${2:-$tmp/coord.jsonl}" "$(jstr "$1")" \
        | env HOME="$tmp" TERM_PROGRAM=Orca PATH="$tmp/bin:$PATH" bash "$DESPACHO" 2>&1); rc=$?
}
confere() { # esperado descrição comando [transcript] [trecho da mensagem]
    [ -n "${MANTEM:-}" ] || rm -rf "$tmp/.cache/fluxo-orca-travas"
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
confere LIVRE 'títulos sem #, caixa livre e negrito' "$ws --spec '**PAPEL:** Escritor
**Comportamento Final**
FORA DO ESCOPO: nada
1. Casos (matriz):'"
confere LIVRE 'spec em CRLF' "$ws --spec-file $tmp/crlf.md"
confere BLOQ 'seção só citada em frase' "$ws --spec 'Papel: escritor
cubra o comportamento final, o que está fora do escopo e os casos'"
confere BLOQ '--spec= inline' "$ws --spec='faça X'"
confere BLOQ '--spec entre aspas duplas sem expansão' "$ws --spec \"faça X\""
confere BLOQ 'crase entre aspas simples é texto' "$ws --spec 'rode `npm test`'"
confere BLOQ '--spec-file relativo' "$ws --spec-file sem.md"
confere BLOQ '--spec-file absoluto depois de cd' "cd /tmp && $ws --spec-file $tmp/sem.md"
confere BLOQ '--spec-file com ~' "$ws --spec-file ~/sem.md"

echo "== o que não dá para ler com certeza passa"
confere LIVRE '$(...) no meio' "$ws --spec \"Papel: escritor
\$(cat $tmp/bom.md)\""
confere LIVRE 'variável no meio' "$ws --spec \"Papel: escritor
\$SECOES\""
confere LIVRE '$(...) depois de texto' "$ws --spec \"Contexto
\$(cat $tmp/bom.md)\""
confere LIVRE 'crase entre aspas duplas' "$ws --spec \"faça \`cat x\`\""
confere LIVRE '`n do PowerShell' "$ws --spec \"Papel: escritor\`nComportamento final\`nFora do escopo\`nCasos\""
TOOL=PowerShell confere LIVRE 'PowerShell: here-string' "$ws --spec @'
Papel: escritor
it's
'@"
confere LIVRE "\$'…'" "$ws --spec \$'faça X'"
confere LIVRE "\$'…\\'…' que o shlex corta" "$ws --spec \$'Papel: escritor\\nit\\'s'"
confere LIVRE "aspas simples com '\\''" "$ws --spec 'faça d'\\''água'"
confere LIVRE 'concatenação' "$ws --spec 'faça '\"$X\""
confere LIVRE 'arquivo regravado no mesmo comando' "cat > $tmp/sem.md <<'EOF'
Papel: revisor
EOF
$ws --spec-file $tmp/sem.md"
confere LIVRE 'arquivo copiado no mesmo comando' "cp $tmp/rev.md $tmp/sem.md && $ws --spec-file $tmp/sem.md"
confere LIVRE 'relativo depois de cd' "cd /tmp && $ws --spec-file sem.md"
confere LIVRE 'bash -c (aninhado)' "bash -c 'orca orchestration worker-start --spec x'"
confere LIVRE '--retry-of' "$ws --retry-of ctx_1 --task task_sem"

confere BLOQ 'terminal pronto' "orca orchestration worker-start --terminal term_x --spec-file $tmp/sem.md"
confere BLOQ 'outro agente' "orca orchestration worker-start --agent codex --spec-file $tmp/sem.md"
confere BLOQ 'segundo worker-start da cadeia' "$ws --spec-file $tmp/rev.md && $ws --spec-file $tmp/sem.md"
confere LIVRE 'heredoc em --spec sem Papel' "$ws --spec \"\$(cat <<'EOF'"$'\nfaça X\nEOF\n)"'
confere LIVRE 'heredoc em --spec de revisor' "$ws --spec \"\$(cat <<'EOF'"$'\nPapel: revisor\nEOF\n)"'
confere LIVRE 'heredoc em --spec-file -' "$ws --spec-file - <<'EOF'"$'\nfaça X\nEOF'
confere LIVRE '--spec-file - por pipe (não dá para conferir)' "cat $tmp/sem.md | $ws --spec-file -"
confere LIVRE '--spec em variável' "$ws --spec \"\$SPEC\""
confere LIVRE '--spec-file inexistente' "$ws --spec-file $tmp/nao-existe.md"
confere LIVRE '--task com spec completo' "$ws --task task_bom"
confere BLOQ '--task com spec sem Papel' "$ws --task task_sem --run run_1" '' 'task-create'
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
    rm -rf "$tmp/.cache/fluxo-orca-travas"
    confere "$1" "despacho: $2" "$3" "$W"
    guarda "$1" "$2" "$3"
}
guarda() { # esperado descrição comando, no formato codex
    rm -rf "$tmp/.cache/fluxo-orca-travas"
    local s r=LIVRE
    s=$(printf '{"tool_name":"Bash","cwd":%s,"tool_input":{"command":%s}}' "$(jstr "$tmp")" "$(jstr "$3")" \
        | env HOME="$tmp" TERM_PROGRAM=Orca PATH="$tmp/bin:$PATH" bash "$GUARDA" codex 2>&1)
    [[ $s == *'"deny"'* ]] && r=BLOQ
    if [ "$r" = "$1" ]; then ok "$1: guarda: $2"; else ruim "esperado $1, veio $r: guarda: $2: $s"; fi
}
entrega BLOQ 'sem seção' "$feito --body 'feito, testado'"
entrega BLOQ 'sem corpo' "$feito"
entrega BLOQ 'evidência só na frase' "$feito --body 'a evidência está no commit'"
entrega LIVRE 'seção com #' "$feito --body 'resumo
## Evidência
- a → b'"
entrega LIVRE 'sem acento, plural, sem #' "$feito --body 'resumo
EVIDENCIAS:
- a → b'"
entrega LIVRE '"Evidência por item:"' "$feito --body 'resumo"$'\n'"Evidência por item:"$'\n'"- a'"
entrega LIVRE '--body-file com a seção' "$feito --body-file $tmp/com.md"
entrega LIVRE '--body-file relativo' "$feito --body-file com.md"
entrega BLOQ '--body-file sem a seção' "$feito --body-file $tmp/nada.md"
entrega LIVRE '--body-file inexistente' "$feito --body-file $tmp/nao-existe.md"
entrega LIVRE '--body de $(cat) não dá para conferir' "$feito --body \"\$(cat $tmp/com.md)\""
entrega LIVRE 'heredoc em --body' "$feito --body \"\$(cat <<'EOF'"$'\n## Evidência\n- a\nEOF\n)"'
entrega LIVRE 'heredoc em --body-file -' "$feito --body-file - <<'EOF'"$'\n## Evidência\n- a\nEOF'
entrega LIVRE 'resumo + $(cat <<EOF) com a evidência' "$feito --body \"resumo
\$(cat <<'EOF'
## Evidência
EOF
)\""
entrega LIVRE 'variável no corpo' "$feito --body \"resumo \$EVID\""
entrega LIVRE "apóstrofo com '\\''" "$feito --body 'd'\\''água' --files-modified x"
entrega LIVRE 'arquivo gravado no mesmo comando' "printf '## Evidência' > $tmp/nada.md && $feito --body-file $tmp/nada.md"
entrega BLOQ 'corpo terminado em )' "$feito --body 'tudo certo (236 ok)'"
entrega BLOQ 'corpo terminado em quebra de linha' "$feito --body 'tudo certo
'"
entrega BLOQ '--type= e encadeado' "true && orca orchestration send --type=worker_done --dispatch-id=ctx_e --outcome=succeeded --body x"
entrega LIVRE '--outcome failed' "${feito/succeeded/failed} --body 'sem acesso'"
entrega LIVRE '--type status' "${feito/worker_done/status} --body x"
entrega LIVRE 'revisor' "${feito/ctx_e/ctx_r} --body x"
entrega LIVRE 'sem Papel no spec' "${feito/ctx_e/ctx_s} --body x"
entrega LIVRE 'brief sem resposta' "${feito/ctx_e/ctx_zz} --body x"
entrega LIVRE 'sem --dispatch-id' 'orca orchestration send --type worker_done --body x'

echo "== teto de bloqueios"
rm -rf "$tmp/.cache/fluxo-orca-travas"
for n in 1 2; do MANTEM=1 confere BLOQ "tentativa $n" "$feito --body x" "$W" 'Evidência'; done
MANTEM=1 confere LIVRE 'terceira tentativa passa' "$feito --body x" "$W"
MANTEM=1 confere BLOQ 'outro dispatch conta à parte' "${feito/ctx_e/ctx_f} --body x" "$W"
rm -rf "$tmp/.cache/fluxo-orca-travas"
MANTEM=1 confere BLOQ 'dentro de $( ) conta uma vez' "x=\$($feito --body x)" "$W"
MANTEM=1 confere BLOQ 'ainda é a segunda' "$feito --body x" "$W"
MANTEM=1 confere LIVRE 'terceira depois do $( )' "$feito --body x" "$W"

echo "== teto no worker-start"
rm -rf "$tmp/.cache/fluxo-orca-travas"
for n in 1 2; do MANTEM=1 confere BLOQ "spec: tentativa $n" "$ws --spec-file $tmp/sem.md" '' '3ª'; done
MANTEM=1 confere LIVRE 'spec: terceira passa' "$ws --spec-file $tmp/sem.md"
MANTEM=1 confere BLOQ 'spec: outro despacho conta à parte' "$ws --spec-file $tmp/outro.md"
rm -rf "$tmp/.cache/fluxo-orca-travas"
for n in 1 2; do MANTEM=1 confere BLOQ "inline: tentativa $n, texto mudando" "$ws --spec 'errado $n'"; done
MANTEM=1 confere LIVRE 'inline: terceira passa' "$ws --spec 'errado 3'"
rm -rf "$tmp/.cache/fluxo-orca-travas"
misto="$ws --spec 'Papel: revisor'; $ws --spec 'x'"
for n in 1 2; do MANTEM=1 confere BLOQ "certo antes do errado, mesmas flags: tentativa $n" "$misto"; done
MANTEM=1 confere LIVRE 'certo antes do errado, mesmas flags: terceira passa' "$misto"
touch -d '1 hour ago' "$tmp"/.cache/fluxo-orca-travas/*
MANTEM=1 confere BLOQ 'contagem vence em 30 min' "$misto"
rm -rf "$tmp/.cache/fluxo-orca-travas"
dois="$ws --spec-file $tmp/sem.md; $ws --spec-file $tmp/outro.md"
for n in 1 2 3 4; do MANTEM=1 confere BLOQ "dois ruins no mesmo comando: tentativa $n" "$dois"; done
MANTEM=1 confere LIVRE 'dois ruins no mesmo comando: sempre há saída' "$dois"

echo "== comando de prova do GUIA"
prova=$(grep -o 'orca orchestration worker-start --agent <id>[^`]*' "$raiz/GUIA.md" | sed 's/<id>/codex/; s#<wt>#/tmp#')
confere LIVRE 'GUIA: prova de despacho' "$prova"

echo "== $total casos, $falhas falhas"
[ "$falhas" = 0 ]
