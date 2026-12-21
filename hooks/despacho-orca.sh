#!/bin/bash
# PreToolUse (Agent|Bash|PowerShell|Edit|Write):
# - Fable bloqueado em qualquer lugar.
# - Num terminal do Orca com Orca no ar (sessão que não é worker): trabalho vai como worker do Orca, em worktree criado pelo Orca;
#   Agent tool só por lista fixa; escritor nativo e edição direta (até 3 arquivos de produção) só com "faixa rápida" pedida pelo dono;
#   worker-start exige a skill delegacao; -p bloqueado.
in=$(cat)
FIM="Não reformule a chamada para escapar deste hook: faça o que a mensagem pede ou pergunte ao usuário."
bloqueia() { echo "$1 $FIM" >&2; exit 2; }
# Fable fora do uso (custo alto sem ganho visível): vale mesmo com o Orca fora do ar.
# Só o que a chamada pede: o modelo da própria sessão é escolha do usuário. Sem python3, olha o JSON inteiro.
ti=$(printf '%s' "$in" | python3 -I -c 'import json,sys; print(json.dumps(json.load(sys.stdin).get("tool_input", {})))' 2>/dev/null) || ti=$in
if printf '%s' "$ti" | grep -qiE '"model"[[:space:]]*:[[:space:]]*"[^"]*fable|--model[= ]+[^ ]*fable'; then
    bloqueia "Fable fora do uso (decisão do usuário): use opus, sonnet ou haiku."
fi
py=""
for p in python3 python; do
    command -v "$p" >/dev/null 2>&1 && "$p" -c '' 2>/dev/null && { py=$p; break; }
done
# TERM_PROGRAM e não ORCA_*: terminal aberto a partir do Orca herda as ORCA_*, mas troca o TERM_PROGRAM.
# Fora de um terminal do Orca ou com o Orca fora do ar não há worker a despachar: nada é bloqueado por aqui.
orca_ativo() {
    [ "${TERM_PROGRAM:-}" = "Orca" ] || return 1
    "${ORCA_CLI_COMMAND:-orca}" status --json >/dev/null 2>&1
}

# Python único: lê o transcript e responde WORKER, SEMTP (transcript ilegível) ou o veredito do modo (agent|bash|edit).
read -r -d '' PY <<'PYEOF'
import json, os, re, subprocess, sys
modo = sys.argv[1]
try: d = json.load(sys.stdin)
except Exception: sys.exit(0)
DISPATCH_RE = re.compile(r"--dispatch-id\s+(ctx_[0-9a-f]+)")
FAIXA_RE = re.compile(r"faixa\s+r[aá]pida", re.I)
REMINDER_RE = re.compile(r"<system-reminder>.*?</system-reminder>", re.S)
SKILL_RE = re.compile(r"\"skill\"\s*:\s*\"(fluxo-orca:)?delegacao\"")
SEG = r"(?:^|[;&|(\n])\s*(?:\w+=\S*\s+)*"
WORKTREE_RE = re.compile(SEG + r"git\s+(?:-C\s+\S+\s+)?worktree\s+add\b")
DESPACHO_RE = re.compile(SEG + r"(?:\S+\s+orchestration\s+worker-start\b|(?:bash\s+)?\S*orca-libera\.sh\b[^;&|\n]*--cria\b)")
def _textos_conteudo(content):
    textos = []
    if isinstance(content, str): textos.append(content)
    elif isinstance(content, list):
        for item in content:
            if isinstance(item, dict) and item.get("type") in ("text", "input_text") and isinstance(item.get("text"), str):
                textos.append(item["text"])
    return textos
def extrair_dispatch_ids_usuario(text):
    ids = []
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line: continue
        try: obj = json.loads(line)
        except Exception:
            ids.extend(DISPATCH_RE.findall(line))
            continue
        if not isinstance(obj, dict): continue
        if obj.get("source") == "MODEL" or obj.get("type") in ("GENERIC", "assistant"): continue
        textos = []
        if obj.get("type") == "USER_INPUT" or obj.get("source") == "USER_EXPLICIT":
            c = obj.get("content")
            if isinstance(c, str): textos.append(c)
        elif obj.get("type") == "user":
            msg = obj.get("message")
            c = msg.get("content") if isinstance(msg, dict) else obj.get("content")
            textos.extend(_textos_conteudo(c))
        elif obj.get("role") == "user":
            textos.extend(_textos_conteudo(obj.get("content")))
        else:
            payload = obj.get("payload")
            if isinstance(payload, dict):
                if payload.get("type") == "user_message" and isinstance(payload.get("message"), str):
                    textos.append(payload["message"])
                elif payload.get("role") == "user":
                    textos.extend(_textos_conteudo(payload.get("content")))
        for t in textos:
            ids.extend(DISPATCH_RE.findall(t))
    return ids
def eh_worker_orca(text):
    ids = extrair_dispatch_ids_usuario(text)
    if not ids: return False
    did = ids[-1]
    handle = os.environ.get("ORCA_TERMINAL_HANDLE") or ""
    if handle:
        cmd_orca = os.environ.get("ORCA_CLI_COMMAND") or "orca"
        try:
            r = subprocess.run([cmd_orca, "orchestration", "worker-show", "--dispatch", did, "--json", "--full"], capture_output=True, text=True, timeout=3)
            if r.returncode == 0:
                try: res = json.loads(r.stdout)
                except Exception: res = None
                if isinstance(res, dict):
                    if res.get("ok") is True:
                        return bool(re.search(r"\"assigneeHandle\"\s*:\s*\"" + re.escape(handle) + r"\"", r.stdout))
                    if res.get("ok") is False:
                        return False
            else:
                err_low = (r.stderr or "").lower()
                out_compact = re.sub(r"\s+", "", r.stdout or "")
                if "not found" in err_low or "\"ok\":false" in out_compact:
                    return False
        except Exception:
            pass
    return True
def faixa_pedida(text):
    # Só texto digitado pelo usuário: tool_result, isMeta, resumo de compactação, lembretes do sistema e preâmbulo de worker não contam.
    for raw in text.splitlines():
        try: o = json.loads(raw)
        except Exception: continue
        if not isinstance(o, dict) or o.get("type") != "user" or o.get("isMeta") or o.get("isCompactSummary"): continue
        msg = o.get("message")
        for t in _textos_conteudo(msg.get("content") if isinstance(msg, dict) else o.get("content")):
            if "--dispatch-id" in t or "dispatched worker" in t: continue
            if FAIXA_RE.search(REMINDER_RE.sub("", t)): return True
    return False
tp = d.get("transcript_path") or d.get("transcriptPath") or ""
text = None
if isinstance(tp, str) and tp and os.path.isfile(tp):
    try: text = open(tp, encoding="utf-8", errors="ignore").read()
    except OSError: pass
if text is not None and eh_worker_orca(text):
    print("WORKER"); sys.exit(0)
ti = d.get("tool_input") if isinstance(d.get("tool_input"), dict) else {}
if modo == "agent":
    print("SEMTP" if text is None else ("FAIXA" if faixa_pedida(text) else "SEMFAIXA")); sys.exit(0)
if modo == "bash":
    cmd = ti.get("command") if isinstance(ti.get("command"), str) else ""
    if WORKTREE_RE.search(cmd): print("WORKTREE")
    elif DESPACHO_RE.search(cmd):
        print("SEMTP" if text is None else ("OK" if SKILL_RE.search(text) else "SEMSKILL"))
    sys.exit(0)
arq = ti.get("file_path") or ""
if not isinstance(arq, str) or not arq: sys.exit(0)
cwd = d.get("cwd") or os.getcwd()
abs_arq = os.path.realpath(os.path.abspath(arq if os.path.isabs(arq) else os.path.join(cwd, arq)))
dir_ = os.path.dirname(abs_arq)
while dir_ and not os.path.isdir(dir_) and dir_ != os.path.dirname(dir_): dir_ = os.path.dirname(dir_)
if not dir_ or not os.path.isdir(dir_): sys.exit(0)
r = subprocess.run(["git", "-C", dir_, "rev-parse", "--show-toplevel"], capture_output=True, text=True, timeout=3)
if r.returncode != 0: sys.exit(0)
raiz = r.stdout.strip()
raiz_real = os.path.realpath(raiz)
try: rel = os.path.relpath(abs_arq, raiz_real).replace("\\", "/")
except ValueError: sys.exit(0)
def eh_prod(p):
    p = p.replace("\\", "/").lstrip("./")
    low = p.lower()
    if any(low.startswith(x) for x in ("test/", "tests/", "docs/", "doc/", "wiki/")): return False
    if any(x in low for x in ("/test/", "/tests/")): return False
    if low.endswith((".md", ".txt")) or ".test." in low or ".spec." in low or p.endswith("Test.php"): return False
    return True
if rel.startswith("..") or not eh_prod(rel): sys.exit(0)
if text is None: print("SEMTP"); sys.exit(0)
if not faixa_pedida(text): print("SEMFAIXA"); sys.exit(0)
st = subprocess.run(["git", "-C", raiz, "status", "--porcelain", "-uall"], capture_output=True, text=True, timeout=3)
if st.returncode != 0: sys.exit(0)
prod = set()
for line in st.stdout.splitlines():
    if len(line) < 4: continue
    part = line[3:].strip()
    if " -> " in part: part = part.split(" -> ", 1)[1].strip()
    part = part.strip("\"")
    if part and eh_prod(part): prod.add(part)
if rel not in prod and len(prod) >= 3:
    print("EXCEDEU")
PYEOF
estado() { printf '%s' "$in" | "$py" -I -c "$PY" "$1"; }

motivo=""
checa_worker=""
tool=$(printf '%s' "$in" | grep -oE '"tool_name"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 | sed -E 's/.*"([^"]*)"$/\1/')
if [ "$tool" = "Agent" ]; then
    tipo=$(printf '%s' "$in" | grep -oE '"subagent_type"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 | sed -E 's/.*"([^"]*)"$/\1/')
    case "$tipo" in
        # O Explore nativo vem com model "inherit" (herda o modelo da sessão) e ignora CLAUDE_CODE_SUBAGENT_MODEL.
        Explore)
            printf '%s' "$in" | grep -qiE '"model"[[:space:]]*:[[:space:]]*"[^"]*haiku' && exit 0
            bloqueia "Explore só com Haiku: repita a chamada com model: \"haiku\" (sem ele, herda o modelo da sessão)." ;;
        Plan|claude-code-guide|web-fetch|statusline-setup) exit 0 ;;
        # Escritor nativo: só com faixa rápida pedida pelo dono (skill delegacao). Sem python3, mantém o comportamento antigo (livre).
        fluxo-orca:escritor)
            [ -n "$py" ] && orca_ativo || exit 0
            case "$(estado agent)" in
                WORKER|FAIXA) exit 0 ;;
                SEMTP) bloqueia "Escritor nativo (fluxo-orca:escritor) só com faixa rápida pedida pelo dono, e o transcript não está legível: faixa rápida não comprovada. Trabalho vai para worker do Orca (skill delegacao)." ;;
                *) bloqueia "Escritor nativo (fluxo-orca:escritor) só quando o dono pede \"faixa rápida\" explicitamente. Sem o pedido, o trabalho vai para worker do Orca, em worktree criado pelo Orca (skill delegacao): orca orchestration worker-start --spec-file ... --worktree new-child." ;;
            esac ;;
        auditoria-pre-subida:*) motivo="Auditor e verificador da auditoria-pre-subida vão como worker do Orca (skill delegacao, passo 5): orca-libera.sh --cria ... --command \"claude --agent $tipo --settings ~/.claude/agents/somente-leitura.json\" e worker-start --terminal <handle>." ;;
        *)
            # Lista fixa: qualquer outro subagent_type (inclusive vazio = general-purpose) é trabalho de worker. Sem python3, filtro antigo por palavras.
            if [ -n "$py" ] || printf '%s' "$in" | grep -qiE 'commit|implement|edit[ae]|refator|revis[aã]o|revise|review|git diff|merge|escritor|worktree da tarefa'; then
                checa_worker=1
                motivo="Trabalho vai como worker do Orca, em worktree criado pelo Orca: skill delegacao -> orca orchestration worker-start --spec-file ... --agent claude --model <id> --effort <nível> --worktree new-child. Agent tool só para Explore (model haiku), Plan, claude-code-guide, web-fetch e statusline-setup; o escritor nativo só com faixa rápida pedida pelo dono."
            fi ;;
    esac
elif [ "$tool" = "Edit" ] || [ "$tool" = "Write" ]; then
    # Edição direta da sessão coordenadora no Orca: só com faixa rápida pedida pelo dono, até 3 arquivos de produção.
    [ "${TERM_PROGRAM:-}" = "Orca" ] || exit 0
    # Edição feita pelo subagente escritor não conta na faixa rápida do coordenador.
    printf '%s' "$in" | grep -qE '"agent_type"[[:space:]]*:[[:space:]]*"(fluxo-orca:)?escritor"' && exit 0
    orca_ativo || exit 0
    if [ -n "$py" ]; then
        case "$(estado edit)" in
            SEMTP) bloqueia "Edição de arquivo de produção na sessão coordenadora no Orca só com faixa rápida pedida pelo dono, e o transcript não está legível: faixa rápida não comprovada. Abra um worktree pelo Orca e despache um worker (skill delegacao)." ;;
            SEMFAIXA) bloqueia "Edição de arquivo de produção na sessão coordenadora no Orca só quando o dono pede \"faixa rápida\" explicitamente. Sem o pedido, abra um worktree pelo Orca e despache um worker (skill delegacao)." ;;
            EXCEDEU) bloqueia "Fora da faixa rápida (>3 arquivos de produção) em sessão coordenadora no Orca: abra um worktree e despache um worker pelo Orca (skill delegacao)." ;;
        esac
    fi
    exit 0
else
    if [ -n "$py" ] && [ "${TERM_PROGRAM:-}" = "Orca" ] && { [ "$tool" = "Bash" ] || [ "$tool" = "PowerShell" ]; } \
        && printf '%s' "$in" | grep -qE 'worker-start|orca-libera|worktree'; then
        if orca_ativo; then
            case "$(estado bash)" in
                WORKTREE) bloqueia "Worktree nasce pelo Orca, não por git worktree add: orca worktree create --parent-worktree path:<coordenador> ou worker-start --worktree new-child (skill delegacao, passo 2)." ;;
                SEMTP) bloqueia "Despacho (worker-start ou orca-libera.sh --cria) exige a skill fluxo-orca:delegacao invocada na sessão, e o transcript não está legível: invocação não comprovada. Invoque a skill delegacao." ;;
                SEMSKILL) bloqueia "Antes de despachar (worker-start ou orca-libera.sh --cria), invoque a skill fluxo-orca:delegacao e siga o processo dela." ;;
            esac
        fi
    fi
    if printf '%s' "$in" | grep -qE '(^|["'"'"';&|( ])(claude|claude-team|agy)(\.exe)?[[:space:]][^;&|]*(-p|--print|--prompt)([[:space:]]|")' \
        && ! printf '%s' "$in" | grep -q '/usage'; then
        motivo="Despacho por -p bloqueado: use worker do Orca (skill orchestration), com o papel que o painel Agent Pool der à conta."
    fi
fi
[ -z "$motivo" ] && exit 0
orca_ativo || exit 0
if [ -n "$checa_worker" ] && [ -n "$py" ]; then
    [ "$(estado agent)" = "WORKER" ] && exit 0
fi
bloqueia "$motivo"
