#!/usr/bin/env bash
# Fecha o ciclo de um worker concluído: libera o dispatch, fecha a aba do terminal que o coordenador criou e solta a vaga do pool (agent-pool slot release).
# Uso: bash ~/.cache/orca-libera.sh --cria <argumentos de orca terminal create>   → imprime o handle e o registra
#      bash ~/.cache/orca-libera.sh <dispatch_id> [...]
#      bash ~/.cache/orca-libera.sh --concluidos <run_id>   → o mesmo para os encerrados do run em aba que esta sessão abriu, menos escritor
# worker-release só fecha o terminal que o próprio worker-start criou; o aberto com `orca terminal create` + --terminal
# volta como retained/external_terminal. Só é fechado aqui o que foi criado pelo --cria e não serve a outro dispatch ativo.
reg="$HOME/.cache/orca-terminais"
pool="$HOME/.agents/bin/agent-pool"; [ -x "$pool" ] || pool=$(command -v agent-pool)
for py in python3 python ""; do [ -n "$py" ] && "$py" -c '' 2>/dev/null && break; done
handle_de() { grep -o "\"$1\": *\"[^\"]*\"" | head -1 | cut -d'"' -f4; }
if [ "${1:-}" = --cria ]; then
    shift
    r=$(orca terminal create "$@" --json 2>&1)
    h=$(printf '%s' "$r" | handle_de handle)
    [ -n "$h" ] || { echo "orca terminal create falhou: $r" >&2; exit 1; }
    mkdir -p "$reg" && printf '%s' "${ORCA_TERMINAL_HANDLE:-}" > "$reg/$h"  # quem abriu: o --concluidos só fecha o próprio
    echo "$h"; exit 0
fi
# --concluidos <run>: troca os argumentos pelos dispatches liberáveis; os mantidos saem no stderr com o motivo.
if [ "${1:-}" = --concluidos ]; then
    [ -n "${2:-}" ] || { echo "uso: orca-libera.sh --concluidos <run_id>" >&2; exit 2; }
    aqui=$(dirname "${BASH_SOURCE[0]}")
    papel="$aqui/papel.py"; [ -f "$papel" ] || papel="$aqui/../../hooks/papel.py"  # ~/.cache ou o repositório
    ids=$("$py" -I -X utf8 -c '
import json, os, runpy, shutil, subprocess, sys
run, reg = sys.argv[1], sys.argv[2]
papel = runpy.run_path(sys.argv[3])["_papel"]
FIM = ("completed", "failed", "cancelled", "abandoned")

def orca(*args):
    r = subprocess.run([shutil.which("orca"), "orchestration", *args, "--json"], capture_output=True, text=True, timeout=30)
    return json.JSONDecoder().raw_decode(r.stdout.lstrip())[0]["result"]

def paginas(chave, *args):
    cursor = None
    while True:
        r = orca(*args, "--limit", "100", *(["--cursor", cursor] if cursor else []))
        yield from r[chave]
        cursor = (r.get("page") or r).get("nextCursor")
        if not cursor:
            return

# Sem --run o Orca só lista o run ligado a este terminal: cada run é lido pelo nome.
runs = dict.fromkeys([run] + [r["id"] for r in paginas("runs", "run-list")])
workers = [(r, w) for r in runs for w in paginas("workers", "worker-list", "--run", r, "--full")]
specs = {t["id"]: t.get("spec") or "" for t in orca("task-list", "--run", run, "--full")["tasks"]}
eu = os.environ.get("ORCA_TERMINAL_HANDLE")
for h in dict.fromkeys(w.get("agentTerminalHandle") for r, w in workers if r == run):
    try:
        with open(os.path.join(reg, h or "-")) as f:
            dono = f.read().strip()
    except OSError:
        continue  # não foi o --cria que abriu
    deles = [(r, w) for r, w in workers if w.get("agentTerminalHandle") == h]  # o mais novo primeiro
    d = deles[0][1]["dispatchId"]
    papeis = [papel(specs.get(w.get("taskId"), "")) for r, w in deles]
    motivo = ("aberto por outra sessão, ou sem o dono no registro" if not eu or dono != eu
              else "tem dispatch ativo" if any(w.get("dispatchStatus") not in FIM for r, w in deles)
              else "também serviu a outro run" if any(r != run for r, w in deles)
              else "escritor, liberar pelo dispatch depois da auditoria aprovada" if "escritor" in papeis
              else "" if any(papeis) else "papel ilegível")
    if motivo:
        print(f"{h}: {motivo}; aba mantida ({d})", file=sys.stderr)
    else:
        # O mais novo libera e fecha a aba; dos anteriores só falta a vaga.
        print(d, *("vaga:" + w["dispatchId"] for r, w in deles[1:]))
' "$2" "$reg" "$papel") || { echo "não deu para ler os runs, workers e tasks no Orca; nada fechado" >&2; exit 1; }
    # shellcheck disable=SC2086  # um id por palavra
    set -- ${ids//$'\r'/}
    [ $# -gt 0 ] || { echo "run sem terminal a fechar"; exit 0; }
fi
[ $# -gt 0 ] || { echo "uso: orca-libera.sh --cria <args> | --concluidos <run_id> | <dispatch_id> [...]" >&2; exit 2; }
rc=0
for d in "$@"; do
    case $d in vaga:*) [ -n "$pool" ] && "$pool" slot release "${d#vaga:}" >/dev/null 2>&1; continue ;; esac
    r=$(orca orchestration worker-release --dispatch "$d" --json 2>&1)
    estado=$(printf '%s' "$r" | handle_de state)
    motivo=$(printf '%s' "$r" | handle_de reason)
    case "$estado" in
        released|already_released|release_pending)
            h=$(orca orchestration worker-show --dispatch "$d" --json --full 2>/dev/null | handle_de agentTerminalHandle)
            [ -n "$h" ] && rm -f "$reg/$h"
            echo "$d: $estado" ;;
        retained)
            show=$(orca orchestration worker-show --dispatch "$d" --json --full 2>/dev/null)
            h=$(printf '%s' "$show" | handle_de agentTerminalHandle)
            run=$(printf '%s' "$show" | handle_de runId)
            outro="?"
            # Terminal reaproveitado: algum dispatch não encerrado do mesmo run ainda o usa. Ilegível → "?" (não fecha).
            if [ -n "$h" ] && [ -n "$run" ] && [ -n "$py" ]; then
                outro=$(orca orchestration worker-list --run "$run" --json --full 2>/dev/null | ORCA_H="$h" ORCA_D="$d" "$py" -I -X utf8 -c '
import json, os, sys
try: ws = json.JSONDecoder().raw_decode(sys.stdin.read().lstrip())[0]["result"]["workers"]
except Exception: print("?"); sys.exit()
fim = ("completed", "failed", "cancelled", "abandoned")
print(next((w["dispatchId"] for w in ws if w.get("agentTerminalHandle") == os.environ["ORCA_H"]
            and w.get("dispatchId") != os.environ["ORCA_D"] and w.get("dispatchStatus") not in fim), ""))')
            fi
            if [ "$motivo" = external_terminal ] && [ -n "$h" ] && [ -f "$reg/$h" ] && [ -z "$outro" ] && orca terminal close --terminal "$h" --json >/dev/null 2>&1; then
                rm -f "$reg/$h"; echo "$d: aba $h fechada"
            elif [ "$outro" = "?" ]; then
                echo "$d: retido; não deu para conferir se o terminal ${h:-?} serve a outro dispatch, aba mantida"
            elif [ -n "$outro" ]; then
                echo "$d: retido; terminal ${h:-?} ainda serve ao dispatch $outro, aba mantida"
            else
                echo "$d: retido (${motivo:-?}), aba mantida; se for do coordenador e estiver ociosa: orca terminal close --terminal ${h:-?}"
            fi ;;
        *) echo "$d: release falhou: $r" >&2; rc=1; continue ;;
    esac
    [ -n "$pool" ] && "$pool" slot release "$d" >/dev/null 2>&1
done
exit $rc
