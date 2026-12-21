#!/bin/bash
# PreToolUse (Agent|Bash|PowerShell|Edit|Write):
# - Fable bloqueado em qualquer lugar.
# - Num terminal do Orca com Orca no ar: trabalho de escrita/revisão vai como worker do Orca; Explore só com Haiku;
#   -p bloqueado; sessão coordenadora fica limitada à faixa rápida (até 3 arquivos de produção).
in=$(cat)
# Fable fora do uso (custo alto sem ganho visível): vale mesmo com o Orca fora do ar.
# Só o que a chamada pede: o modelo da própria sessão é escolha do usuário. Sem python3, olha o JSON inteiro.
ti=$(printf '%s' "$in" | python3 -I -c 'import json,sys; print(json.dumps(json.load(sys.stdin).get("tool_input", {})))' 2>/dev/null) || ti=$in
if printf '%s' "$ti" | grep -qiE '"model"[[:space:]]*:[[:space:]]*"[^"]*fable|--model[= ]+[^ ]*fable'; then
    echo "Fable fora do uso (decisão do usuário): use opus, sonnet ou haiku." >&2
    exit 2
fi
motivo=""
tool=$(printf '%s' "$in" | grep -oE '"tool_name"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 | sed -E 's/.*"([^"]*)"$/\1/')
if [ "$tool" = "Agent" ]; then
    tipo=$(printf '%s' "$in" | grep -oE '"subagent_type"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 | sed -E 's/.*"([^"]*)"$/\1/')
    case "$tipo" in
        # O Explore nativo vem com model "inherit" (herda o modelo da sessão) e ignora CLAUDE_CODE_SUBAGENT_MODEL.
        Explore)
            printf '%s' "$in" | grep -qiE '"model"[[:space:]]*:[[:space:]]*"[^"]*haiku' && exit 0
            echo "Explore só com Haiku: repita a chamada com model: \"haiku\" (sem ele, herda o modelo da sessão)." >&2
            exit 2 ;;
        claude-code-guide|Plan) exit 0 ;;
        # Escritor nativo: tarefa de uma frente no worktree da sessão, sem worker (skill delegacao, "Escritor nativo").
        fluxo-orca:escritor) exit 0 ;;
        auditoria-pre-subida:*) motivo="Auditor e verificador da auditoria-pre-subida vão como worker do Orca (skill delegacao, passo 5): orca-libera.sh --cria ... --command \"claude --agent $tipo --settings ~/.claude/agents/somente-leitura.json\" e worker-start --terminal <handle>." ;;
    esac
    if [ -z "$motivo" ] && printf '%s' "$in" | grep -qiE 'commit|implement|edit[ae]|refator|revis[aã]o|revise|review|git diff|merge|escritor|worktree da tarefa'; then
        motivo="Trabalho de escrita/revisão vai como worker do Orca: skill orchestration -> orca orchestration worker-start --spec ... --agent claude --model <id> --effort <nível>. Agent tool só para consulta read-only (Explore, claude-code-guide, Plan)."
    fi
elif [ "$tool" = "Edit" ] || [ "$tool" = "Write" ]; then
    # Faixa rápida (só em sessão coordenadora dentro do Orca): até 3 arquivos de produção.
    [ "${TERM_PROGRAM:-}" = "Orca" ] || exit 0
    # Edição feita pelo subagente escritor não conta na faixa rápida do coordenador.
    printf '%s' "$in" | grep -qE '"agent_type"[[:space:]]*:[[:space:]]*"(fluxo-orca:)?escritor"' && exit 0
    orca_cmd=${ORCA_CLI_COMMAND:-orca}
    "$orca_cmd" status --json >/dev/null 2>&1 || exit 0
    py=""
    for p in python3 python; do
        command -v "$p" >/dev/null 2>&1 && "$p" -c '' 2>/dev/null && { py=$p; break; }
    done
    if [ -n "$py" ]; then
        excedeu=$(printf '%s' "$in" | "$py" -I -c '
import json, os, re, subprocess, sys
try: d = json.load(sys.stdin)
except Exception: sys.exit(0)
DISPATCH_RE = re.compile(r"--dispatch-id\s+(ctx_[0-9a-f]+)")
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
tp = d.get("transcript_path") or d.get("transcriptPath") or ""
if isinstance(tp, str) and tp and os.path.isfile(tp):
    try:
        if eh_worker_orca(open(tp, encoding="utf-8", errors="ignore").read()):
            sys.exit(0)
    except OSError:
        pass
ti = d.get("tool_input") if isinstance(d.get("tool_input"), dict) else {}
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
')
        if [ "$excedeu" = "EXCEDEU" ]; then
            echo "Fora da faixa rápida (>3 arquivos de produção) em sessão coordenadora no Orca: abra um worktree e despache um worker pelo Orca (skill delegacao)." >&2
            exit 2
        fi
    fi
    exit 0
elif printf '%s' "$in" | grep -qE '(^|["'"'"';&|( ])(claude|claude-team|agy)(\.exe)?[[:space:]][^;&|]*(-p|--print|--prompt)([[:space:]]|")' \
    && ! printf '%s' "$in" | grep -q '/usage'; then
    motivo="Despacho por -p bloqueado: use worker do Orca (skill orchestration), com o papel que o painel Agent Pool der à conta."
fi
[ -z "$motivo" ] && exit 0
# Fora de um terminal do Orca (outro terminal, IDE) não há worker a despachar: subagente liberado.
# TERM_PROGRAM e não ORCA_*: terminal aberto a partir do Orca herda as ORCA_*, mas troca o TERM_PROGRAM.
[ "${TERM_PROGRAM:-}" = "Orca" ] || exit 0
# Orca fora do ar: não trava o trabalho.
orca_cmd=${ORCA_CLI_COMMAND:-orca}
"$orca_cmd" status --json >/dev/null 2>&1 || exit 0
echo "$motivo" >&2
exit 2
