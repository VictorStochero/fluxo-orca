#!/bin/bash
# Prova do vigia de saúde e da liberação com o contrato V3 do Orca.
raiz=$(cd "$(dirname "$0")/.." && pwd)
falhas=0
# macOS não tem timeout.
for py in python3 python; do "$py" -c '' 2>/dev/null && break; done
limite() { if command -v timeout >/dev/null 2>&1; then timeout "$@"; else perl -e 'alarm shift; exec @ARGV' "$@"; fi; }
# Relógio controlado: sleep avança o prazo sem esperar um minuto real.
relogio() {
    local data; data=$(command -v date)
    echo 0 > "$h/relogio"
    cat > "$h/bin/date" <<EOF
#!/bin/bash
if [ "\$*" = +%s ]; then echo \$(( \$("$data" +%s) + \$(cat "$h/relogio") )); else "$data" "\$@"; fi
EOF
    cat > "$h/bin/sleep" <<EOF
#!/bin/bash
echo \$(( \$(cat "$h/relogio") + \$1 )) > "$h/relogio"
EOF
    chmod +x "$h/bin/date" "$h/bin/sleep"
}
# Carência e limpeza: worker working sem progresso alerta uma vez; a rodada seguinte não repete; estado de dispatch encerrado é apagado.
h=$(mktemp -d); mkdir -p "$h/bin" "$h/.cache/orca-saude" "$h/wt"
git -C "$h/wt" init -q && git -C "$h/wt" -c user.name=t -c user.email=t@t commit -q --allow-empty -m t
wt="$h/wt"; command -v cygpath >/dev/null 2>&1 && wt=$(cygpath -m "$h/wt")
cat > "$h/bin/orca" <<EOF
#!/bin/bash
case "\$*" in
    *worker-list*--full*) echo '{"ok":true,"result":{"workers":[{"dispatchId":"ctx_p","dispatchStatus":"dispatched","projection":{"stage":{"worker":"ready","activity":"working"},"liveness":{"verdict":"live"},"workspace":{"id":"r::$wt"}}},{"dispatchId":"ctx_fim","dispatchStatus":"completed","projection":{}}]}}' ;;
    *check*--peek*) echo '{"ok":true,"result":{"messages":[]}}' ;;
    *worker-read*) echo '{"ok":true,"result":{"transcript":{"messages":[{"timestamp":1}],"limited":false}}}' ;;
    *check*) echo check >> "$h/checks"; sleep 60; echo '{"ok":true,"result":{}}' ;;
esac
EOF
chmod +x "$h/bin/orca"
relogio
# Windows: o Python do script chama o orca pelo PATHEXT; o .cmd repassa ao stub bash.
command -v cygpath >/dev/null 2>&1 && printf '@"%s" "%s" %%*\r\n' "$(cygpath -w "$(command -v bash)")" "$(cygpath -m "$h/bin/orca")" > "$h/bin/orca.cmd"
e="$h/.cache/orca-saude"
printf '{"progresso": %s, "timestamp": 1, "commit": "%s", "atividade": "working"}' "$(( $(date +%s) - 600 ))" "$(git -C "$h/wt" rev-parse HEAD)" > "$e/.estado-ctx_p.json"
echo '{}' > "$e/.estado-ctx_fim.json"
um=$(HOME="$h" PATH="$h/bin:$PATH" ORCA_ESPERA_PARADO_MIN=1 bash "$raiz/skills/delegacao/orca-espera.sh" --max-min 1 2>&1)
# Rearme logo depois do alerta: as primeiras rodadas não podem repetir (carência de 1 min).
dois=$(HOME="$h" PATH="$h/bin:$PATH" ORCA_ESPERA_PARADO_MIN=1 limite 10 bash "$raiz/skills/delegacao/orca-espera.sh" --max-min 1 2>&1)
if printf '%s' "$um" | grep -q '!! ctx_p parado' && ! printf '%s' "$dois" | grep -q '!!'; then echo "ok   carência: alerta uma vez, sem laço"
else echo "FALHA carência"; printf '1:\n%s\n2:\n%s\n' "$um" "$dois" | sed 's/^/     /'; falhas=$((falhas + 1)); fi
if [ ! -e "$e/.estado-ctx_fim.json" ]; then echo "ok   estado de dispatch encerrado apagado"; else echo "FALHA limpeza do estado"; falhas=$((falhas + 1)); fi
rm -rf "$h"

# Saída enxuta: worker com stub configurável (atividade).
cena() { # atividade
    h=$(mktemp -d); mkdir -p "$h/bin" "$h/wt"
    git -C "$h/wt" init -q && git -C "$h/wt" -c user.name=t -c user.email=t@t commit -q --allow-empty -m t
    wt="$h/wt"; command -v cygpath >/dev/null 2>&1 && wt=$(cygpath -m "$h/wt")
    cat > "$h/bin/orca" <<EOF2
#!/bin/bash
case "\$*" in
    *worker-list*--full*) echo '{"ok":true,"result":{"workers":[{"dispatchId":"ctx_k","dispatchStatus":"dispatched","agentTerminalHandle":"term_k","projection":{"stage":{"worker":"ready","activity":"$1"},"liveness":{"verdict":"live"},"workspace":{"id":"r::$wt"}}}]}}' ;;
    *worker-read*) echo '{"ok":true,"result":{"transcript":{"messages":[{"timestamp":1}],"limited":false}}}' ;;
    *terminal*read*) cat "$h/tela.json" 2>/dev/null || echo '{"ok":true,"result":{"terminal":{"tail":["pronto"]}}}' ;;
    *check*--peek*) cat "$h/msgs.json" 2>/dev/null || echo '{"ok":true,"result":{"messages":[]}}' ;;
    *check*) echo check >> "$h/checks"; sleep 60; echo '{"ok":true,"result":{}}' ;;
esac
EOF2
    chmod +x "$h/bin/orca"
    relogio
    command -v cygpath >/dev/null 2>&1 && printf '@"%s" "%s" %%*\r\n' "$(cygpath -w "$(command -v bash)")" "$(cygpath -m "$h/bin/orca")" > "$h/bin/orca.cmd"
}
roda() { HOME="$h" PATH="$h/bin:$PATH" ORCA_ESPERA_PARADO_MIN=10 bash "$raiz/skills/delegacao/orca-espera.sh" --max-min 1 2>&1; }
cena working
um=$(roda)
git -C "$h/wt" -c user.name=t -c user.email=t@t commit -q --allow-empty -m novo
dois=$(roda)
if [ "$(printf '%s\n' "$um" | wc -l)" = 2 ] && [ "$(printf '%s\n' "$dois" | wc -l)" = 2 ]; then echo "ok   sem novidade imprime somente resumo e rearme"
else echo "FALHA saída sem novidade"; printf '%s\n' "$um" "$dois"; falhas=$((falhas + 1)); fi
if printf '%s' "$um" | grep -q '^Sem novidade em 1 min; ctx_k último commit [0-9a-f]* (.*)\.$' && printf '%s' "$um" | grep -q 'Rearmar'; then echo "ok   resumo no fim"
else echo "FALHA resumo"; printf '%s\n' "$um" | sed 's/^/     /'; falhas=$((falhas + 1)); fi
if [ ! -e "$h/checks" ]; then echo "ok   vigia não consome correspondência"; else echo "FALHA vigia chamou check"; falhas=$((falhas + 1)); fi
echo '{"ok":true,"result":{"messages":[{"id":"msg_x","type":"worker_done","subject":"pronto"}]}}' > "$h/msgs.json"
out=$(roda)
if printf '%s' "$out" | grep -q '^!! mensagem worker_done msg_x pronto' && [ ! -e "$h/checks" ]; then echo "ok   mensagem não lida acorda sem consumir"
else echo "FALHA mensagem não lida"; printf '%s\n' "$out" | sed 's/^/     /'; falhas=$((falhas + 1)); fi
rm -rf "$h"
for atividade in done waiting blocked; do
    cena "$atividade"
    out=$(roda)
    if ! printf '%s' "$out" | grep -q '!!'; then echo "ok   $atividade fica a cargo do wake do Orca"
    else echo "FALHA $atividade"; printf '%s\n' "$out"; falhas=$((falhas + 1)); fi
    rm -rf "$h"
done

# Limite de cota: estourado na tela do worker e perto de estourar pelo agent-pool status --json.
cena working
echo '{"ok":true,"result":{"terminal":{"tail":["Error: 403 You'"'"'ve reached your 5-hour usage limit.","> "]}}}' > "$h/tela.json"
out=$(roda)
if printf '%s' "$out" | grep -q '!! ctx_k bateu limite de cota: .*5-hour usage limit'; then echo "ok   limite estourado na tela do worker avisa"
else echo "FALHA limite na tela"; printf '%s\n' "$out" | sed 's/^/     /'; falhas=$((falhas + 1)); fi
out=$(roda)
if ! printf '%s' "$out" | grep -q 'bateu limite'; then echo "ok   mesmo limite não avisa de novo"
else echo "FALHA limite repetido"; printf '%s\n' "$out" | sed 's/^/     /'; falhas=$((falhas + 1)); fi
echo '{"ok":true,"result":{"terminal":{"tail":["  5-hour limit reached ∙ resets 3pm","> "]}}}' > "$h/tela.json"
out=$(roda)
if printf '%s' "$out" | grep -q 'bateu limite de cota: 5-hour limit reached'; then echo "ok   formato 'limit reached' do Claude avisa"
else echo "FALHA limit reached"; printf '%s\n' "$out" | sed 's/^/     /'; falhas=$((falhas + 1)); fi
echo '{"ok":true,"result":{"terminal":{"tail":["Tests: 429 passed","use Illuminate\\\\Cache\\\\RateLimiter;","> "]}}}' > "$h/tela.json"
out=$(roda)
if ! printf '%s' "$out" | grep -q 'bateu limite'; then echo "ok   429 de teste e RateLimiter não são limite"
else echo "FALHA falso positivo de limite"; printf '%s\n' "$out" | sed 's/^/     /'; falhas=$((falhas + 1)); fi
rm -f "$h/tela.json"
# agent-pool falso no PATH: status --json devolve $h/status.json; sai com o código de $h/rc.
cat > "$h/bin/agent-pool" <<EOF2
#!/bin/bash
echo "\$*" >> "$h/pool.log"
[ "\$1 \$2" = "status --json" ] || exit 2
[ -f "$h/rc" ] && exit \$(cat "$h/rc")
cat "$h/status.json"
EOF2
chmod +x "$h/bin/agent-pool"
medida() { # conta curta longa [inativa]
    printf '{"fila":{"modo":"banco","testes":[]},"pool":{"escolha":"ritmo","teto":0,"contas":[{"conta":"%s","total":1,"livres":1,"inativa":%s,"medida":{"conta":"%s","estado":"ok","curta":%s,"longa":%s}}]}}' "$1" "${4:-false}" "$1" "$2" "$3" > "$h/status.json"
}
medida codex 92 10
out=$(ORCA_ESPERA_COTA_MIN=1 roda)
if printf '%s' "$out" | grep -q '^!! cota acima de 80%: codex 5h 92%$' && printf '%s' "$out" | grep -q 'agent-pool writer --reserve'; then echo "ok   cota acima de 80% avisa antes de estourar (agent-pool status --json)"
else echo "FALHA aviso de cota"; printf '%s\n' "$out" | sed 's/^/     /'; falhas=$((falhas + 1)); fi
out=$(ORCA_ESPERA_COTA_MIN=1 roda)
if ! printf '%s' "$out" | grep -q 'cota acima'; then echo "ok   mesma conta não avisa de novo"
else echo "FALHA aviso de cota repetido"; printf '%s\n' "$out" | sed 's/^/     /'; falhas=$((falhas + 1)); fi
c=$(ls "$h"/.cache/orca-saude/.cota-avisada.*.consulta 2>/dev/null | head -1)
[ -n "$c" ] && ok_int=1 || ok_int=0
rm -f "$h/pool.log"
out=$(ORCA_ESPERA_COTA_MIN=10 roda)
if [ "$ok_int" = 1 ] && [ ! -e "$h/pool.log" ]; then echo "ok   intervalo da consulta vale entre rearmes (sem chamar o agent-pool)"
else echo "FALHA intervalo entre rearmes"; falhas=$((falhas + 1)); fi
# Falha do agent-pool: não avisa e não apaga o que já foi avisado.
echo 1 > "$h/rc"; touch -d '20 minutes ago' "$c"
out=$(ORCA_ESPERA_COTA_MIN=10 roda)
rm -f "$h/rc"; touch -d '20 minutes ago' "$c"
out=$(ORCA_ESPERA_COTA_MIN=10 roda)
if ! printf '%s' "$out" | grep -q 'cota acima'; then echo "ok   falha do agent-pool não apaga o que já foi avisado"
else echo "FALHA falha apagou deduplicação"; printf '%s\n' "$out" | sed 's/^/     /'; falhas=$((falhas + 1)); fi
# Conta inativa não avisa; a janela semanal conta e a 5h baixa não.
rm -f "$h/.cache/orca-saude/.cota-avisada"*
medida claude-b 95 95 true
out=$(ORCA_ESPERA_COTA_MIN=1 roda)
if ! printf '%s' "$out" | grep -q 'cota acima'; then echo "ok   conta inativa não avisa"
else echo "FALHA conta inativa avisou"; falhas=$((falhas + 1)); fi
rm -f "$h/.cache/orca-saude/.cota-avisada"*
medida pessoal 50 85
out=$(ORCA_ESPERA_COTA_MIN=1 roda)
if printf '%s' "$out" | grep -q '^!! cota acima de 80%: pessoal semana 85%$' && ! printf '%s' "$out" | grep -q 'pessoal 5h'; then echo "ok   janela semanal avisa, 5h baixa não"
else echo "FALHA janela semanal"; printf '%s\n' "$out" | sed 's/^/     /'; falhas=$((falhas + 1)); fi
# Sem agent-pool instalado o vigia segue, sem aviso de cota.
rm -f "$h/bin/agent-pool" "$h/.cache/orca-saude/.cota-avisada"*
out=$(ORCA_ESPERA_COTA_MIN=1 roda)
if ! printf '%s' "$out" | grep -q 'cota acima' && printf '%s' "$out" | grep -q '^Sem novidade'; then echo "ok   sem agent-pool o vigia não quebra"
else echo "FALHA sem agent-pool"; printf '%s\n' "$out" | sed 's/^/     /'; falhas=$((falhas + 1)); fi
rm -rf "$h"

# orca-libera: só fecha terminal criado pelo --cria e que nenhum dispatch ativo do run usa.
libera() { # nome registrado(sim|nao) outro_ativo(sim|nao|ilegivel) fecha_esperado(sim|nao)
    local h; h=$(mktemp -d); mkdir -p "$h/bin"
    local outro='' ; [ "$3" = sim ] && outro=',{"dispatchId":"ctx_b","dispatchStatus":"dispatched","agentTerminalHandle":"term_t","projection":{}}'
    # Indentado como o worker-list real (uma chave por linha).
    printf '%s' '{"ok":true,"result":{"workers":[{"dispatchId":"ctx_a","dispatchStatus":"completed","agentTerminalHandle":"term_t","projection":{}}'"$outro"']}}' \
        | "$py" -m json.tool > "$h/lista.json"
    [ "$3" = ilegivel ] && echo '{"ok":true,"result":' > "$h/lista.json"
    # worker-show --full real: indentado, runId em dispatch e o handle do terminal em worker.
    printf '%s' '{"ok":true,"result":{"dispatch":{"id":"ctx_a","runId":"run_t","status":"completed"},"worker":{"dispatchId":"ctx_a","state":"succeeded","agentTerminalHandle":"term_t"}}}' \
        | "$py" -m json.tool > "$h/show.json"
    cat > "$h/bin/orca" <<EOF
#!/bin/bash
case "\$*" in
    *"terminal create"*) echo '{"ok":true,"result":{"terminal":{"handle":"term_t"}}}' ;;
    *worker-release*) echo '{"ok":true,"result":{"state":"retained","reason":"external_terminal"}}' ;;
    *worker-show*--full*) cat "$h/show.json" ;;
    *worker-list*--full*) cat "$h/lista.json" ;;
    *worker-show*) echo '{"ok":true,"result":{"dispatchId":"ctx_a","state":"completed","terminal":"term_t"}}' ;;
    *worker-list*) echo '{"ok":true,"result":{"workers":[{"dispatchId":"ctx_b","state":"working","terminal":"term_t"}]}}' ;;
    *"terminal close"*) echo fechou >> "$h/fechou"; echo '{"ok":true}' ;;
esac
EOF
    printf '#!/bin/bash
echo "$*" >> "%s/pool.log"
' "$h" > "$h/bin/agent-pool"
    chmod +x "$h/bin/orca" "$h/bin/agent-pool"
    [ "$2" = sim ] && HOME="$h" PATH="$h/bin:$PATH" bash "$raiz/skills/delegacao/orca-libera.sh" --cria --worktree x >/dev/null
    saida=$(HOME="$h" PATH="$h/bin:$PATH" bash "$raiz/skills/delegacao/orca-libera.sh" ctx_a 2>&1)
    fechou=nao; [ -s "$h/fechou" ] && fechou=sim
    if [ "$fechou" = "$4" ]; then echo "ok   $1"; else echo "FALHA $1 (fechou=$fechou): $saida"; falhas=$((falhas + 1)); fi
    if grep -qx 'slot release ctx_a' "$h/pool.log" 2>/dev/null; then echo "ok   $1: solta a vaga (agent-pool slot release)"; else echo "FALHA $1: vaga não solta"; falhas=$((falhas + 1)); fi
    rm -rf "$h"
}
libera "libera fecha terminal criado e ocioso" sim nao sim
libera "libera mantém terminal reaproveitado por dispatch ativo" sim sim nao
libera "libera mantém terminal não criado pelo --cria" nao nao nao
libera "libera mantém terminal quando o worker-list é ilegível" sim ilegivel nao

# orca-libera --concluidos: só fecha worker encerrado, não escritor, em terminal que esta sessão abriu pelo --cria.
h=$(mktemp -d); mkdir -p "$h/bin" "$h/.cache/orca-terminais"
w() { printf '{"dispatchId":"ctx_%s","taskId":"task_%s","runId":"%s","dispatchStatus":"%s","agentTerminalHandle":"term_%s"}' "$1" "$2" "$3" "$4" "$5"; }
printf '{"ok":true,"result":{"workers":[%s,%s,%s,%s,%s],"nextCursor":"p2"}}' "$(w aud rev run_x completed aud)" "$(w esc esc run_x completed esc)" \
    "$(w ativo rev run_x completed ativo)" "$(w outra rev run_x completed outra)" "$(w ileg nada run_x completed ileg)" > "$h/x1.json"
# Segunda página: terminal reaproveitado (o mais novo primeiro) e um terminal que não passou pelo --cria.
printf '{"ok":true,"result":{"workers":[%s,%s,%s]}}' "$(w reuso2 rev run_x failed reuso)" "$(w reuso1 rev run_x completed reuso)" \
    "$(w solto rev run_x completed solto)" > "$h/x2.json"
printf '{"ok":true,"result":{"workers":[%s]}}' "$(w fora rev run_y dispatched ativo)" > "$h/y.json"
echo '{"ok":true,"result":{"tasks":[{"id":"task_rev","spec":"Papel: auditor"},{"id":"task_esc","spec":"Papel: escritor"}]}}' > "$h/tasks.json"
cat > "$h/bin/orca" <<EOF
#!/bin/bash
[ -f "$h/quebrado" ] && case "\$*" in *"\$(cat "$h/quebrado")"*) exit 1 ;; esac
d=\$(printf '%s' "\$*" | sed -n 's/.*--dispatch \([a-z0-9_]*\).*/\1/p'); t=\${d#ctx_}; t=\${t%[12]}
case "\$*" in
    *"terminal create"*) echo '{"ok":true,"result":{"terminal":{"handle":"term_novo"}}}' ;;
    *run-list*) echo '{"ok":true,"result":{"runs":[{"id":"run_x"},{"id":"run_y"}]}}' ;;
    *"worker-list --run run_x"*"--cursor p2"*) cat "$h/x2.json" ;;
    *"worker-list --run run_x"*) cat "$h/x1.json" ;;
    *"worker-list --run run_y"*) cat "$h/y.json" ;;
    *"task-list --run run_x"*) cat "$h/tasks.json" ;;
    *worker-release*) echo '{"ok":true,"result":{"state":"retained","reason":"external_terminal"}}' ;;
    *worker-show*) echo "{\"ok\":true,\"result\":{\"dispatch\":{\"runId\":\"run_x\"},\"worker\":{\"agentTerminalHandle\": \"term_\$t\"}}}" ;;
    *"terminal close"*) echo "\$4" >> "$h/fechou"; echo '{"ok":true}' ;;
esac
EOF
mkdir -p "$h/.agents/bin"
printf '#!/bin/bash\necho "$*" >> "%s/pool.log"\n' "$h" > "$h/.agents/bin/agent-pool"
chmod +x "$h/bin/orca" "$h/.agents/bin/agent-pool"
command -v cygpath >/dev/null 2>&1 && printf '@"%s" "%s" %%*\r\n' "$(cygpath -w "$(command -v bash)")" "$(cygpath -m "$h/bin/orca")" > "$h/bin/orca.cmd"
orca_libera() { HOME="$h" PATH="$h/bin:$PATH" ORCA_CLI_COMMAND='' ORCA_TERMINAL_HANDLE=term_eu bash "$raiz/skills/delegacao/orca-libera.sh" "$@" 2>&1; }
confere() { # nome condição…
    local nome=$1; shift
    if "$@"; then echo "ok   $nome"; else echo "FALHA $nome"; printf '%s\n' "$saida" | sed 's/^/     /'; falhas=$((falhas + 1)); fi
}
disse() { printf '%s' "$saida" | grep -q "$1"; }
saida=$(orca_libera --cria --worktree x)
confere '--cria grava quem abriu' [ "$(cat "$h/.cache/orca-terminais/term_novo" 2>/dev/null)" = term_eu ]
for t in aud esc ativo ileg reuso; do echo term_eu > "$h/.cache/orca-terminais/term_$t"; done
echo term_alheio > "$h/.cache/orca-terminais/term_outra"
for falha_em in run-list 'worker-list --run run_y' task-list; do
    echo "$falha_em" > "$h/quebrado"
    saida=$(orca_libera --concluidos run_x)
    confere "--concluidos: sem ler $falha_em, nada fecha" [ ! -e "$h/fechou" ]
    confere "--concluidos: sem ler $falha_em, diz por quê" disse 'nada fechado'
done
rm -f "$h/quebrado"
saida=$(orca_libera --concluidos run_x)
confere '--concluidos fecha o auditor e o terminal reaproveitado, uma vez cada' [ "$(sort "$h/fechou" | tr '\n' ' ')" = 'term_aud term_reuso ' ]
confere '--concluidos solta a vaga de cada dispatch fechado' [ "$(grep -c -e ctx_aud -e ctx_reuso "$h/pool.log")" = 3 ]
confere '--concluidos mantém escritor e diz por quê' disse 'term_esc.*escritor'
confere '--concluidos mantém terminal ativo em outro run e diz por quê' disse 'term_ativo: tem dispatch ativo'
confere '--concluidos mantém o de outra sessão e diz por quê' disse 'term_outra.*outra sessão'
confere '--concluidos mantém papel ilegível e diz por quê' disse 'term_ileg.*papel ilegível'
confere '--concluidos não cita o que não passou pelo --cria' [ "$(printf '%s' "$saida" | grep -c term_solto)" = 0 ]
confere '--concluidos não diz "retido" para o que acabou de fechar' [ "$(printf '%s' "$saida" | grep -c retido)" = 0 ]
saida=$(orca_libera --concluidos); rc=$?
confere '--concluidos sem run mostra o uso' [ "$rc" = 2 ]
rm -rf "$h"

[ $falhas = 0 ] && echo "TUDO OK" || { echo "$falhas falha(s)"; exit 1; }
