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
printf '# Plano\n' > "$tmp/plano.md"
bom=$'Papel: escritor\n'"Plano aprovado: $tmp/plano.md"$'\nAuditoria: depois da tarefa 3; o resto no fim\n'"$sec"
printf '%s' "$bom" > "$tmp/bom.md"
printf 'faça X\n' > "$tmp/sem.md"
printf 'Papel: revisor\nolhe o diff\n' > "$tmp/rev.md"
printf 'Papel: escritor\r\nPlano aprovado: %s\r\nAuditoria: única — pequena\r\nComportamento final:\r\nFora do escopo:\r\nCasos:\r\n' "$tmp/plano.md" > "$tmp/crlf.md"
sed 's/^Auditoria: .*/Auditoria: única\r/' "$tmp/crlf.md" > "$tmp/crlf-unica.md"
grep -v '^Auditoria:' "$tmp/bom.md" > "$tmp/sem-aud.md"
printf 'resumo\n\n## Evidência\n- caso → teste\n\n## Tentei quebrar\n- x → nada\n' > "$tmp/com.md"
printf 'resumo\n\n## Evidência\n- caso → teste\n' > "$tmp/so-ev.md"
printf 'resumo sem a seção\n' > "$tmp/nada.md"
printf 'faça Y\n' > "$tmp/outro.md"

# Orca falso: brief devolve o preâmbulo com o spec do dispatch; task-list devolve os specs das tasks.
# Como o real, fala UTF-8 sem escapar o acento.
real=$(command -v python3)
mkdir "$tmp/bin"
cat > "$tmp/bin/orca" <<E
#!$real -IXutf8
import json, sys
json.dumps = lambda o, _d=json.dumps: _d(o, ensure_ascii=False)
specs = {"ctx_e": "Papel: escritor\nfaça", "ctx_f": "Papel: escritor\nfaça", "ctx_r": "Papel: revisor\nolhe", "ctx_s": "faça",
         "ctx_a": "Papel: escritor\nÍndice → Á “ok”", "task_mec": "Papel: mecânico",
         "task_bom": "$(printf '%s' "$bom" | sed ':a;N;$!ba;s/\n/\\n/g')", "task_sem": "faça", "task_rev": "Papel: revisor",
         "task_aud": "$(sed ':a;N;$!ba;s/\n/\\n/g' "$tmp/sem-aud.md")"}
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

# ANSI=1 simula o Windows com Python <= 3.14: sem "-X utf8", a página ANSI vale para stdio, open() e subprocess.
mkdir "$tmp/ansi"
latin=$(locale -a 2>/dev/null | grep -im1 'iso88591$')
cat > "$tmp/ansi/python3" <<A
#!/bin/bash
for a in "\$@"; do [ "\$a" = utf8 ] && exec $real "\$@"; done
args=(); for a in "\$@"; do [ "\$a" = -I ] || args+=("\$a"); done  # -I ignoraria PYTHONIOENCODING
LC_ALL=$latin PYTHONIOENCODING=cp1252 exec $real -X utf8=0 "\${args[@]}"
A
chmod +x "$tmp/ansi/python3"; cp "$tmp/ansi/python3" "$tmp/ansi/python"
caminho="${ANSI:+$tmp/ansi:}$tmp/bin:$PATH"
# Como o harness, manda o acento em UTF-8, sem escapar.
jstr() { "$real" -X utf8 -c 'import json,sys; print(json.dumps(sys.argv[1], ensure_ascii=False))' "$1"; }
printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","input":{"skill":"delegacao"}}]}}\n' > "$tmp/coord.jsonl"
printf '{"type":"user","message":{"content":"orca orchestration send --type worker_done --dispatch-id ctx_e"}}\n' > "$tmp/worker.jsonl"
despacho() { # comando [transcript]: código de saída em rc, mensagem em msg
    msg=$(printf '{"tool_name":"%s","cwd":%s,"transcript_path":"%s","tool_input":{"command":%s}}' "${TOOL:-Bash}" "$(jstr "$tmp")" "${2:-$tmp/coord.jsonl}" "$(jstr "$1")" \
        | env HOME="$tmp" TERM_PROGRAM=Orca PATH="$caminho" timeout 10 bash "$DESPACHO" 2>&1); rc=$?
}
confere() { # esperado descrição comando [transcript] [trecho da mensagem]
    [ -n "${MANTEM:-}" ] || rm -rf "$tmp/.cache/fluxo-orca-travas"
    despacho "$3" "${4:-}"
    local r=LIVRE; [ $rc = 2 ] && r=BLOQ
    [ $rc = 124 ] && r=TRAVOU  # o harness soltaria a chamada no timeout, mas o hook não pode ficar preso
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
**Plano aprovado:** $tmp/plano.md
- **AUDITORIA:** depois da tarefa 2
**Comportamento Final**
FORA DO ESCOPO: nada
1. Casos (matriz):'"
confere LIVRE 'spec em CRLF' "$ws --spec-file $tmp/crlf.md"
confere BLOQ 'seção só citada em frase' "$ws --spec 'Papel: escritor
cubra o comportamento final, o que está fora do escopo e os casos'"
confere BLOQ '--spec= inline' "$ws --spec='faça X'"
confere BLOQ '--spec entre aspas duplas sem expansão' "$ws --spec \"faça X\""
confere BLOQ 'crase entre aspas simples é texto' "$ws --spec 'rode \`npm test\`'" '' 'a linha "Papel'
confere BLOQ '--spec-file relativo' "$ws --spec-file sem.md"
confere BLOQ '--spec-file absoluto depois de cd' "cd /tmp && $ws --spec-file $tmp/sem.md"
confere BLOQ '--spec-file com ~' "$ws --spec-file ~/sem.md"

echo "== escritor exige o arquivo do plano aprovado"
plano() { printf '%s\n%s' 'Papel: escritor' "$1"$'\nAuditoria: única — pequena\n'"$sec"; }
confere BLOQ 'escritor sem a linha Plano aprovado' "$ws --spec '$(plano x)'" '' 'Plano aprovado'
confere BLOQ 'Plano aprovado com arquivo inexistente' "$ws --spec '$(plano "Plano aprovado: $tmp/nao-existe.md")'" '' 'Plano aprovado'
confere BLOQ 'Plano aprovado só citado em frase' "$ws --spec '$(plano "siga o plano aprovado: $tmp/plano.md")'" '' 'Plano aprovado'
confere LIVRE 'caminho relativo, com crases e texto depois' "$ws --spec '$(plano 'Plano aprovado: `plano.md` (só a Parte 2)')'"
confere LIVRE 'caminho com ~ e texto depois' "$ws --spec '$(plano 'Plano aprovado: ~/plano.md (só a Parte 2)')'"
if command -v cygpath >/dev/null 2>&1; then
    m=$(cygpath -m "$tmp/plano.md")
    confere LIVRE 'Windows: caminho do Git Bash (/c/...)' "$ws --spec '$(plano "Plano aprovado: /${m%%:*}${m#*:}")'"
fi
rm -rf "$tmp/.cache/fluxo-orca-travas"
for n in 1 2; do MANTEM=1 confere BLOQ "sem o plano: tentativa $n" "$ws --spec '$(plano x)'"; done
MANTEM=1 confere LIVRE 'sem o plano: terceira passa' "$ws --spec '$(plano x)'"

echo "== escritor exige o ponto de auditoria"
aud() { printf '%s\n%s\n%s' 'Papel: escritor' "Plano aprovado: $tmp/plano.md" "$1"$'\n'"$sec"; }
pede='sem a linha "Auditoria'
for l in 'x' 'Auditoria:' 'Auditoria: —' 'siga a auditoria: depois da tarefa 3' 'Auditoria anterior: depois da tarefa 3' 'Unicamente no fim'; do
    confere BLOQ "sem a linha: $l" "$ws --spec '$(aud "$l")'" '' "$pede"
done
for v in 'única' 'Única.' 'única —' 'única -' 'única:' 'única ()' 'UNICA' '**única**' '_única_' 'auditoria única' '"única"' '"auditoria única"' '(única)' \
    '<ponto>' '`<ponto>`' 'única — <motivo>' '<ponto> | única — <motivo>'; do
    confere BLOQ "Auditoria: $v" "$ws --spec '$(aud "Auditoria: $v")'" '' "$pede"
done
for v in 'depois da tarefa 3 (root); o resto no fim' 'única — mudança pequena' 'única: mudança pequena' 'única (mudança pequena)' \
    'única, porque é pequena' 'UNICA - pequena' 'auditoria única — pequena' '"única" — pequena' 'unicamente depois da tarefa 2' 'depois da migration de <base>'; do
    confere LIVRE "Auditoria: $v" "$ws --spec '$(aud "Auditoria: $v")'"
done
for v in 'nenhuma' 'nenhum' 'não' 'nao' 'sem' 'sem auditoria' 'não se aplica' 'não precisa' 'n/a' 'nenhuma.' '**nenhuma**' '"não"' 'NENHUMA' \
    'nenhuma auditoria' 'não há' 'não é necessária' 'não precisa de auditoria' 'sem pontos de auditoria' 'nenhuma — <motivo>' 'nada' 'não é necessário' 'dispensada' 'desnecessária' \
    'única no fim' 'única, no final' 'única ao final' 'auditoria única no fim' 'só no fim' 'não aplicável' 'no fim' 'uma só, no fim' \
    'uma única no fim' 'única no fim da branch' 'no final da branch' 'única, no fim do PR' 'não requer' 'não requer auditoria'; do
    confere BLOQ "negação sem motivo: $v" "$ws --spec '$(aud "Auditoria: $v")'" '' "$pede"
done
for v in 'nenhuma — só texto' 'não se aplica: só texto' 'sem auditoria (só texto)' 'n/a: só texto' 'não antes da tarefa 3' 'sem parar até a tarefa 2' \
    'nenhuma até a tarefa 4; depois dela, parcial' 'sem risco' 'não há risco' 'ponto A' 'semana que vem' 'dispensada: só texto' \
    'no fim da tarefa 2' 'ao final da 3' 'só no fim da migration' 'no ponto A' 'no PR 1' 'uma por tarefa' 'única no fim — só texto' \
    'única — não requer root' 'não aplicável: só texto'; do
    confere LIVRE "com motivo ou ponto: $v" "$ws --spec '$(aud "Auditoria: $v")'"
done
for l in '**Auditoria:** depois da tarefa 1' '**Auditoria**: única — pequena' '- Auditoria: depois da tarefa 1' '> Auditoria: única — pequena' '## auditoria : depois da tarefa 1'; do
    confere LIVRE "forma: $l" "$ws --spec '$(aud "$l")'"
done
confere BLOQ 'forma: negrito e lista, única sem motivo' "$ws --spec '$(aud '- **Auditoria:** única')'" '' "$pede"
confere LIVRE 'duas linhas, uma válida' "$ws --spec '$(aud $'Auditoria: única\nAuditoria: depois da tarefa 1')'"
confere BLOQ '--spec-file sem a linha' "$ws --spec-file $tmp/sem-aud.md" '' "$pede"
confere BLOQ '--spec-file em CRLF, única sem motivo' "$ws --spec-file $tmp/crlf-unica.md" '' "$pede"
confere BLOQ '--task sem a linha' "$ws --task task_aud" '' "$pede"
confere BLOQ 'mensagem mostra a forma do ponto' "$ws --spec-file $tmp/sem-aud.md" '' 'Auditoria: <ponto>'
confere BLOQ 'mensagem mostra a forma da única' "$ws --spec-file $tmp/sem-aud.md" '' 'Auditoria: única — <motivo>'
rm -rf "$tmp/.cache/fluxo-orca-travas"
for n in 1 2; do MANTEM=1 confere BLOQ "sem o ponto: tentativa $n" "$ws --spec-file $tmp/sem-aud.md"; done
MANTEM=1 confere LIVRE 'sem o ponto: terceira passa' "$ws --spec-file $tmp/sem-aud.md"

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
confere LIVRE 'concatenação com variável' "$ws --spec 'faça '\"\$X\""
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
guarda() { # esperado descrição comando [trecho do motivo] [entrada JSON pronta], no formato codex
    rm -rf "$tmp/.cache/fluxo-orca-travas"
    local s r=LIVRE entrada=${5:-}
    [ -n "$entrada" ] || entrada=$(printf '{"tool_name":"Bash","cwd":%s,"tool_input":{"command":%s}}' "$(jstr "$tmp")" "$(jstr "$3")")
    s=$(printf '%s' "$entrada" | env HOME="$tmp" TERM_PROGRAM=Orca PATH="$caminho" timeout 10 bash "$GUARDA" codex 2>&1); [ $? = 124 ] && r=TRAVOU
    [[ $s == *'"deny"'* ]] && r=BLOQ
    if [ "$r" = "$1" ] && { [ -z "${4:-}" ] || [[ $s == *"$4"* ]]; }; then ok "$1: guarda: $2"; else ruim "esperado $1, veio $r: guarda: $2: $s"; fi
}
protege() { # esperado descrição entrada-JSON
    local r=LIVRE
    printf '%s' "$3" | env HOME="$tmp" PATH="$caminho" bash "$raiz/hooks/protege-config.sh" >/dev/null 2>&1; [ $? = 2 ] && r=BLOQ
    if [ "$r" = "$1" ]; then ok "$1: protege-config: $2"; else ruim "esperado $1, veio $r: protege-config: $2"; fi
}
nao_cita() { # trecho que a mensagem do último confere não pode ter
    if [[ $msg == *"$1"* ]]; then ruim "a mensagem cita $1: $msg"; else ok "a mensagem não cita $1"; fi
}
entrega BLOQ 'sem seção' "$feito --body 'feito, testado'"
entrega BLOQ 'sem corpo' "$feito"
entrega BLOQ 'evidência só na frase' "$feito --body 'a evidência está no commit'"
entrega LIVRE 'seção com #' "$feito --body 'resumo
## Evidência
- a → b
## Tentei quebrar
- x → nada'"
entrega LIVRE 'sem acento, plural, sem #' "$feito --body 'resumo
EVIDENCIAS:
- a → b
TENTEI QUEBRAR:
- x'"
entrega LIVRE '"Evidência por item:"' "$feito --body 'resumo"$'\n'"Evidência por item:"$'\n'"- a"$'\n'"Tentei quebrar: nada'"
ev=$'resumo\n## Evidência\n- a\n'
for t in '## Tentei quebrar' '### O que tentei quebrar' 'O que tentei quebrar:' 'o que tentei quebrar' '**O que tentei quebrar:** vazio'; do
    entrega LIVRE "segunda seção: $t" "$feito --body '$ev$t'"
done
confere BLOQ 'sem as duas: cita Evidência' "$feito --body x" "$W" '"Evidência"'
confere BLOQ 'sem as duas: cita Tentei quebrar' "$feito --body x" "$W" '"Tentei quebrar"'
entrega BLOQ 'só Evidência' "$feito --body '$ev'"
confere BLOQ 'só Evidência: cita a que falta' "$feito --body '$ev'" "$W" '"Tentei quebrar"'
nao_cita 'Evidência'
entrega BLOQ 'só Tentei quebrar' "$feito --body '## Tentei quebrar"$'\n'"- x'"
confere BLOQ 'só Tentei quebrar: cita a que falta' "$feito --body '## Tentei quebrar"$'\n'"- x'" "$W" '"Evidência"'
nao_cita 'Tentei quebrar'
entrega BLOQ '"tentei quebrar" só na frase' "$feito --body '${ev}eu tentei quebrar e nada'"
entrega BLOQ 'frase que começa com "Tentei quebrar"' "$feito --body '${ev}Tentei quebrar com entrada vazia e passou'"
entrega BLOQ '--body-file só com Evidência' "$feito --body-file $tmp/so-ev.md"
rm -rf "$tmp/.cache/fluxo-orca-travas"
for n in 1 2; do MANTEM=1 confere BLOQ "só Evidência: tentativa $n" "$feito --body '$ev'" "$W"; done
MANTEM=1 confere LIVRE 'só Evidência: terceira passa' "$feito --body '$ev'" "$W"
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

echo "== acento e bytes que o cp1252 não tem (Á, Í, ”)"
printf '\xef\xbb\xbfPapel: revisor\n' > "$tmp/bom8.md"
printf 'Papel: mec\xe2nico\n' > "$tmp/ansi.md"
printf '\xff\xfeP\0a\0p\0e\0l\0' > "$tmp/utf16.md"
confere LIVRE 'spec-file com BOM' "$ws --spec-file $tmp/bom8.md"
confere LIVRE 'spec-file gravado em ANSI (PowerShell 5.1) não se lê com certeza' "$ws --spec-file $tmp/ansi.md"
confere LIVRE 'spec-file em UTF-16' "$ws --spec-file $tmp/utf16.md"
confere LIVRE 'task de mecânico' "$ws --task task_mec"
confere BLOQ 'spec com acento sem Papel' "$ws --spec 'Índice → Á “ok”'" '' 'a linha "Papel'
entrega BLOQ 'brief com Í, Á e →, corpo sem a seção' "${feito/ctx_e/ctx_a} --body x"
entrega LIVRE 'brief com Í e corpo acentuado com a seção' "${feito/ctx_e/ctx_a} --body '## Evidência
- Á → “ok”
## Tentei quebrar
- Í'"
guarda BLOQ 'sem evidência e git push' "$feito --body x && git push" 'Comando remoto'
guarda BLOQ 'com evidência e git push' "$feito --body '## Evidência
- Á → “ok”
## Tentei quebrar
- x' && git push" 'Comando remoto'
guarda BLOQ 'git push com bytes fora do cp1252' 'git push origin main # Á “ok”' 'Comando remoto'
confere BLOQ 'git worktree add com bytes fora do cp1252' 'git worktree add ../Á'
alvo="$tmp/.claude/settings.json"
protege BLOQ 'grava config protegida, com Á' "$(printf '{"tool_name":"Bash","cwd":"%s","tool_input":{"command":%s}}' "$tmp" "$(jstr "echo x > $alvo # Á “ok”")")"
meio=$(printf '{"tool_name":"Bash","cwd":"%s","tool_input":{"command":"echo x > %s # \\ud800"}}' "$tmp" "$alvo")
guarda BLOQ 'surrogate solto na mensagem não derruba a guarda' - 'arquivo protegido' "$meio"
protege BLOQ 'surrogate solto na mensagem' "$meio"

echo "== arquivo só vale se for comum e nada antes puder tê-lo regravado"
mkfifo "$tmp/cano"
mkdir "$tmp/novo"; printf 'Papel: revisor\n' > "$tmp/novo/sem.md"
{ printf 'x%.0s' $(seq 500001); printf '\nPapel: revisor\n## Evidência\n'; } > "$tmp/grande.md"
heredoc=" <<'EOF'"$'\n'"$bom"$'\n'"EOF"
for f in /dev/stdin /dev/fd/0 /proc/self/fd/0; do
    confere LIVRE "--spec-file $f com heredoc" "$ws --spec-file $f$heredoc"
    entrega LIVRE "--body-file $f com heredoc" "$feito --body-file $f <<'EOF'"$'\n## Evidência\n- a\nEOF'
done
for f in "$tmp/cano" "$tmp" "$tmp/grande.md" "<(cat $tmp/sem.md)"; do
    confere LIVRE "--spec-file ${f#"$tmp"}" "$ws --spec-file $f"
    entrega LIVRE "--body-file ${f#"$tmp"}" "$feito --body-file $f"
done
for antes in './gera.sh &&' "cp $tmp/novo/*.md $tmp/ &&" './gera.sh |' './gera.sh;' "git checkout . &&" "export X=1 &&" \
    "cd /tmp # c"$'\n'"./gera.sh"$'\n' "for i in 1; do"; do
    confere LIVRE "spec: antes roda ${antes%%$'\n'*}" "$antes $ws --spec-file $tmp/sem.md"
    entrega LIVRE "corpo: antes roda ${antes%%$'\n'*}" "$antes $feito --body-file $tmp/nada.md"
done
confere LIVRE 'spec: $( ) no próprio comando roda antes' "$ws --task-title \"\$(./gera.sh)\" --spec-file $tmp/sem.md"
entrega LIVRE 'corpo: $( ) no próprio comando roda antes' "$feito --files-modified \"\$(./gera.sh)\" --body-file $tmp/nada.md"
confere BLOQ 'spec: comando depois não conta' "$ws --spec-file $tmp/sem.md && ~/.agents/bin/agent-pool slot swap a b"
entrega BLOQ 'corpo: comando depois não conta' "$feito --body-file $tmp/nada.md && ./limpa.sh"
confere BLOQ 'spec: atribuição antes não grava' "X=1"$'\n'"$ws --spec-file $tmp/sem.md"
confere LIVRE "spec: aspas em comentários escondem um comando" "# can't"$'\n'"./gera.sh"$'\n'"# won't"$'\n'"$ws --spec-file $tmp/sem.md"
entrega BLOQ 'corpo: cd antes não grava' "cd /tmp && $feito --body-file $tmp/nada.md"
confere BLOQ 'spec: linha continuada com \' "orca orchestration worker-start \\"$'\n'"  --agent claude --spec-file=$tmp/sem.md"

echo "== agent-pool antes não desliga a conferência (despacho normal)"
ap='~/.agents/bin/agent-pool'
for antes in "$ap slot take pessoal res-x &&" "$ap slot swap res-x ctx_1;" "$ap slot release res-x &&" "$ap slot free res-x &&" \
    "$ap writer --reserve t &&" "$ap status;" "$ap status"$'\n' "\"$ap\" slot take a res-x &&" "'$ap' status &&" "\"\$HOME/.agents/bin/agent-pool\" status &&" \
    "$tmp/.agents/bin/agent-pool.cmd status &&" "$ap status && $ap slot take a res-x && cd /tmp &&"; do
    confere BLOQ "spec: confere depois de ${antes//"$tmp"/}" "$antes $ws --spec-file $tmp/sem.md"
    entrega BLOQ "corpo: confere depois de ${antes//"$tmp"/}" "$antes $feito --body-file $tmp/nada.md"
done
for antes in "$ap status |" "$ap status ||" "$ap status &" "$ap status > $tmp/x &&" "$ap status >> $tmp/x;" "$ap status 2>/dev/null &&" "$ap status &> $tmp/x &&" \
    "orca status | $ap status &&" "x=\$($ap status) &&" "$ap config get a.b &&" "$ap test -- ./gera.sh &&" "$ap slot list &&" "$ap &&" \
    "agent-pool status &&" "./.agents/bin/agent-pool status &&" "/tmp/agent-pool status &&" "bash $ap status &&" "$ap status && ./gera.sh &&" "($ap status) &&" "orca status > $tmp/x &&" "cd /tmp > $tmp/x &&" "> $tmp/x;"; do
    confere LIVRE "spec: incerto depois de ${antes//"$tmp"/}" "$antes $ws --spec-file $tmp/sem.md"
    entrega LIVRE "corpo: incerto depois de ${antes//"$tmp"/}" "$antes $feito --body-file $tmp/nada.md"
done

echo "== matriz: aspas x caractere, num argumento antes do arquivo"
# Entre aspas simples ou escapado o caractere é texto e a trava confere; entre aspas duplas só a crase e o $( ) agem.
m() { # aspas esperado-despacho esperado-guarda argumento
    confere "$2" "matriz spec: $1 $n" "$ws --task-title $4 --spec-file $tmp/sem.md"
    confere "$2" "matriz corpo: $1 $n" "$feito --subject $4 --body-file $tmp/nada.md" "$W"
    guarda "$3" "matriz corpo: $1 $n" "$feito --subject $4 --body-file $tmp/nada.md"
}
cru=('#1' '`x`' '$(x)' 'a;b' 'a&&b' 'a|b' 'a>b' $'a\nb')
esc=('\#1' '\`x\`' '\$\(x\)' 'a\;b' 'a\&\&b' 'a\|b' 'a\>b' $'a\\\nb')
dup=(BLOQ LIVRE LIVRE BLOQ BLOQ BLOQ BLOQ BLOQ)
gesc=(BLOQ BLOQ BLOQ LIVRE LIVRE LIVRE BLOQ LIVRE)  # o separador de comandos da guarda ignora a barra: passa
for k in "${!cru[@]}"; do
    c=${cru[k]}; n=${c//$'\n'/\\n}
    m simples BLOQ BLOQ "'t $c'"
    m duplas "${dup[k]}" "${dup[k]}" "\"t $c\""
    m escapado BLOQ "${gesc[k]}" "${esc[k]}"
done
# Sem aspas o caractere age: entre um comando anterior e o despacho.
for e in 'BLOQ orca status;' 'BLOQ orca status &&' 'LIVRE orca status |' "LIVRE orca status > $tmp/x;" $'BLOQ orca status\n' \
    $'BLOQ # nota #1\n' 'LIVRE x=`date`;' 'LIVRE x=$(date);'; do
    n=${e#* }; n=${n//$'\n'/\\n}
    confere "${e%% *}" "matriz spec: sem aspas ${n//"$tmp"/}" "${e#* } $ws --spec-file $tmp/sem.md"
    entrega "${e%% *}" "matriz corpo: sem aspas ${n//"$tmp"/}" "${e#* } $feito --body-file $tmp/nada.md"
done
confere BLOQ 'comentário no fim da linha' "$ws --spec-file $tmp/sem.md # can't"
confere LIVRE "\$'…\\'' não esconde um comando" "echo \$'a\\'' ; ./gera.sh \$'b\\'' && $ws --spec-file $tmp/sem.md"
confere LIVRE "\$'…' com \\' entre dois orca" "orca x \$'a\\'' ; ./gera.sh ; orca y \\' && $ws --spec-file $tmp/sem.md"
confere BLOQ "\$'…' antes, sem comando escondido" "orca x \$'a\\'b' && $ws --spec-file $tmp/sem.md"

echo "== mesmo nome, cd e texto que parece flag"
mkdir "$tmp/a" "$tmp/b"; printf 'Papel: revisor\n' > "$tmp/a/spec.md"; printf 'x\n' > "$tmp/b/spec.md"
confere BLOQ 'dois spec.md: o 2º sem Papel' "$ws --spec-file $tmp/a/spec.md && $ws --spec-file $tmp/b/spec.md"
confere BLOQ 'dois spec.md: o 1º sem Papel' "$ws --spec-file $tmp/b/spec.md && $ws --spec-file $tmp/a/spec.md"
entrega BLOQ '--report-path igual ao --body-file' "$feito --body-file $tmp/nada.md --report-path $tmp/nada.md"
confere LIVRE 'cd antes, arquivo relativo: incerto' "cd b && $ws --spec-file spec.md"
confere BLOQ 'cd antes, arquivo absoluto: confere' "cd \"\$D\" && $ws --spec-file $tmp/sem.md"
confere BLOQ 'cd depois não conta' "$ws --spec-file sem.md && cd b"
entrega BLOQ 'cd afeta só o relativo do mesmo comando' "cd b && $feito --body-file $tmp/nada.md"
confere BLOQ 'saída para outro arquivo' "$ws --spec-file $tmp/sem.md --json > $tmp/out.json"
for depois in "> $tmp/sem.md" '> "$F"' "| tee $tmp/sem.md" "&& rm $tmp/sem.md"; do
    confere LIVRE "mesmo arquivo depois: ${depois//"$tmp"/}" "$ws --spec-file $tmp/sem.md $depois"
done
confere LIVRE 'HOME trocado antes' "HOME=/x; $ws --spec-file ~/sem.md"
entrega BLOQ '--outcome failed só citado' "$feito --subject 'sem --outcome failed' --body 'x'"
entrega BLOQ '--body só citado' "$feito --subject 'falta --body'"
confere BLOQ "--spec em aspas simples concatenadas" "$ws --spec 'faça ''X'"

echo "== falha do papel.py não libera o que outra guarda nega"
falha() { # descrição corpo-da-função
    mkdir -p "$tmp/q"; cp "$raiz/hooks/guarda-externos.sh" "$raiz/hooks/despacho-orca.sh" "$tmp/q/"
    printf 'import os\ndef falta_na_entrega(*a):\n    %s\nfalta_no_spec = falta_na_entrega\n' "$2" > "$tmp/q/papel.py"
    local DESPACHO="$tmp/q/despacho-orca.sh" GUARDA="$tmp/q/guarda-externos.sh"
    guarda BLOQ "$1: worker_done && git push" "$feito --body x && git push" 'Comando remoto'
    confere BLOQ "$1: worker_done && git worktree add" "$feito --body x && git worktree add ../x" '' 'git worktree add'
    confere BLOQ "$1: worker-start && grava produção" "$ws --spec x && echo y > $raiz/hooks/papel.py" '' 'faixa rápida'
}
falha 'SystemExit' 'raise SystemExit(0)'
falha 'processo morto' 'os._exit(0)'
falha 'mensagem não imprimível' 'return "\ud800"'

echo "== toda chamada de Python dos .sh em UTF-8"
sem=$(grep -rnE '(python3|"\$py"|"\$p") +-' "$raiz/hooks" "$raiz/skills" --include='*.sh' | grep -vF -e "-c ''" -e 'X utf8')
if [ -z "$sem" ]; then ok 'nenhuma sem -X utf8'; else ruim "sem -X utf8: $sem"; fi

echo "== $total casos, $falhas falhas${ANSI:+ (página ANSI)}"
[ "$falhas" = 0 ]; st=$?
[ -n "${ANSI:-}" ] || { echo "== a matriz inteira de novo, na página ANSI"; ANSI=1 bash "$0" || st=1; }
exit $st
