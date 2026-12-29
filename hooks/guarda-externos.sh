#!/bin/bash
# PreToolUse universal dos CLIs externos (agy, codex, gemini, kimi, zcode, opencode):
# Aplica paridade com os hooks do Claude Code: Fable, anti-bypass, bulk replace, SQL remoto em transação,
# despacho/faixa rápida no Orca, worktree solto, guia Laravel e controle de ações remotas (force_ask/ask em sessão humana; deny em worker).
# Uso: guarda-externos.sh [exit2|agy|codex|gemini]
formato=${1:-exit2}
in=$(cat)

py=""
for p in python3 python; do
    command -v "$p" >/dev/null 2>&1 && "$p" -c '' 2>/dev/null && { py=$p; break; }
done

decisao_out=""
motivo=""

if [ -n "$py" ]; then
    resultado=$(printf '%s' "$in" | "$py" -I -X utf8 -c '
import json, os, re, runpy, subprocess, sys, time

raw_in = sys.stdin.read()
try:
    data = json.loads(raw_in)
except Exception:
    sys.exit(0)

if not isinstance(data, dict):
    sys.exit(0)

formato = sys.argv[1]
home = os.environ.get("HOME") or os.environ.get("USERPROFILE") or os.path.expanduser("~")
cwd = data.get("cwd") or os.getcwd()
config_dirs = [os.environ["CLAUDE_CONFIG_DIR"]] if os.environ.get("CLAUDE_CONFIG_DIR") else []

def out(tipo, msg):
    # Surrogate solto no comando não pode derrubar a decisão: saída vazia libera.
    print(f"{tipo}\t{msg}".encode("utf-8", "replace").decode())
    sys.exit(0)

# --- Orca ativo? (memoizado) ---
_orca_ok = None
def orca_no_ar():
    global _orca_ok
    if _orca_ok is not None:
        return _orca_ok
    if os.environ.get("TERM_PROGRAM") != "Orca":
        _orca_ok = False
        return False
    cmd_orca = os.environ.get("ORCA_CLI_COMMAND") or "orca"
    try:
        r = subprocess.run([cmd_orca, "status", "--json"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=3)
        _orca_ok = (r.returncode == 0)
    except Exception:
        _orca_ok = False
    return _orca_ok

# --- Transcript: sessão humana confirmada vs worker (fail-closed) ---
DISPATCH_RE = re.compile(r"--dispatch-id\s+(ctx_[0-9a-f]+)")

def _textos_conteudo(content):
    textos = []
    if isinstance(content, str):
        textos.append(content)
    elif isinstance(content, list):
        for item in content:
            if isinstance(item, dict) and item.get("type") in ("text", "input_text") and isinstance(item.get("text"), str):
                textos.append(item["text"])
    return textos

def extrair_dispatch_ids_usuario(text):
    ids = []
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        try:
            obj = json.loads(line)
        except Exception:
            ids.extend(DISPATCH_RE.findall(line))
            continue
        if not isinstance(obj, dict):
            continue
        if obj.get("source") == "MODEL" or obj.get("type") in ("GENERIC", "assistant"):
            continue
        textos = []
        if obj.get("type") == "USER_INPUT" or obj.get("source") == "USER_EXPLICIT":
            c = obj.get("content")
            if isinstance(c, str):
                textos.append(c)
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

def dono_do_dispatch(did, handle, espera):
    # Status do dispatch se for deste terminal; False = não é; None = o Orca não respondeu.
    cmd_orca = os.environ.get("ORCA_CLI_COMMAND") or "orca"
    try:
        r = subprocess.run([cmd_orca, "orchestration", "worker-show", "--dispatch", did, "--json", "--full"], capture_output=True, text=True, timeout=espera)
        if r.returncode == 0:
            try:
                res = json.loads(r.stdout)
            except Exception:
                res = None
            if isinstance(res, dict):
                if res.get("ok") is True:
                    if not re.search(r"\"assigneeHandle\"\s*:\s*\"" + re.escape(handle) + r"\"", r.stdout):
                        return False
                    try:
                        return str(res["result"]["dispatch"]["status"])
                    except (KeyError, TypeError):
                        return ""
                if res.get("ok") is False:
                    return False
        else:
            err_low = (r.stderr or "").lower()
            out_compact = re.sub(r"\s+", "", r.stdout or "")
            if "not found" in err_low or "\"ok\":false" in out_compact:
                return False
    except Exception:
        pass
    return None

def eh_worker_orca(text):
    ids = extrair_dispatch_ids_usuario(text)
    if not ids:
        return False
    handle = os.environ.get("ORCA_TERMINAL_HANDLE") or ""
    if not (handle and orca_no_ar()):
        return True
    # Posição no texto não diz qual é o vigente (citação e resumo de compactação vêm depois): quem decide é o Orca.
    recentes = list(dict.fromkeys(reversed(ids)))
    if dono_do_dispatch(recentes[0], handle, 3) is not False:
        return True
    # Anterior só se for deste terminal e em andamento (ex-worker que virou coordenador não conta); com prazo,
    # porque hook que estoura o timeout libera a chamada.
    prazo = time.monotonic() + 2
    for did in recentes[1:]:
        resta = prazo - time.monotonic()
        if resta <= 0:
            break
        if dono_do_dispatch(did, handle, resta) in ("pending", "dispatched"):
            return True
    return False

tp = data.get("transcript_path") or data.get("transcriptPath") or ""
tp_text = ""
tp_exists = False
if isinstance(tp, str) and tp:
    if os.path.isfile(tp):
        tp_exists = True
        try:
            with open(tp, encoding="utf-8", errors="ignore") as f:
                tp_text = f.read()
        except OSError:
            pass

confirmado_worker = tp_exists and eh_worker_orca(tp_text)
tem_transcript_humano = tp_exists and not confirmado_worker

# --- Fable fora do uso (vale em qualquer contexto) ---
if re.search(r"\"model\"\s*:\s*\"[^\"]*fable|--model[= ]+[^ ]*fable", raw_in, re.I):
    out("DENY", "Fable fora do uso (decisão do usuário): use opus, sonnet ou haiku.")

def real_safe(path):
    try:
        if os.path.exists(path):
            return os.path.realpath(path)
        parent = os.path.dirname(path)
        if parent and os.path.exists(parent):
            return os.path.join(os.path.realpath(parent), os.path.basename(path))
    except OSError:
        pass
    return os.path.abspath(path)

def norm_cmp(path):
    p = path.replace("\\", "/")
    return p.lower() if os.name == "nt" else p

def expand_home(path, base_home):
    if path == "~":
        return base_home
    if path.startswith("~/") or path.startswith("~\\"):
        return os.path.join(base_home, path[2:])
    return path

def resolve_abs(raw):
    s = raw.strip().strip("\"\x27")
    s = re.sub(r"^(?:\$\{?(?:HOME|USERPROFILE)\}?|%USERPROFILE%)(?=[\\/]|$)", lambda _: home, s, flags=re.I)
    s = expand_home(s, home)
    if re.match(r"^(?:/|[A-Za-z]:[/\\]|\\\\)", s):
        return os.path.abspath(s)
    return os.path.abspath(os.path.join(cwd, s))

def resolve_path(raw):
    return norm_cmp(real_safe(resolve_abs(raw)))

protected = {
    os.path.join(home, ".agents", "agent-pool", "config.json"),
    os.path.join(home, ".agents", "bin", "agent-pool"),
    os.path.join(home, ".agents", "bin", "agent-pool.cmd"),
    os.path.join(home, ".claude", "settings.json"),
    os.path.join(home, ".claude", "settings.local.json"),
    os.path.join(home, ".codex", "hooks.json"),
    os.path.join(home, ".codex", "config.toml"),
    os.path.join(home, ".gemini", "config", "hooks.json"),
    os.path.join(home, ".gemini", "settings.json"),
}
for d in config_dirs:
    ed = expand_home(d, home)
    protected.add(os.path.join(ed, "settings.json"))
    protected.add(os.path.join(ed, "settings.local.json"))

protected_norm = {norm_cmp(real_safe(os.path.abspath(p))) for p in protected}
home_norm = norm_cmp(real_safe(os.path.abspath(home))).rstrip("/")
claude_dyn_re = re.compile(r"^" + re.escape(home_norm) + r"/\.claude-[^/]+/settings(?:\.local)?\.json$")

def is_protected(raw):
    if not raw or not home:
        return False
    alvo = resolve_path(raw)
    return alvo in protected_norm or bool(claude_dyn_re.match(alvo))

tool_name = str(data.get("tool_name") or data.get("tool") or "")
tool_input = data.get("tool_input") if isinstance(data.get("tool_input"), dict) else {}
tool_call = data.get("toolCall") if isinstance(data.get("toolCall"), dict) else {}
tc_name = str(tool_call.get("name") or "")
tc_args = tool_call.get("args") if isinstance(tool_call.get("args"), dict) else {}

# --- Bulk replace via parâmetro replace_all ---
if tool_input.get("replace_all") is True or tc_args.get("replace_all") is True:
    out("DENY", "Bulk replace bloqueado (sed -i, perl -i, replace_all): edite uma ocorrência por vez.")

# --- Subagentes (Claude Agent / agy invoke_subagent) ---
SUB_ESCRITA_RE = re.compile(r"commit|implement|edit[ae]|refator|revis[aã]o|revise|review|git diff|merge|escritor|worktree da tarefa", re.I)
if tool_name == "Agent" and orca_no_ar():
    sub_type = str(tool_input.get("subagent_type") or "")
    if sub_type == "Explore":
        if not re.search(r"\"model\"\s*:\s*\"[^\"]*haiku", raw_in, re.I):
            out("DENY", "Explore só com Haiku: repita a chamada com model: \"haiku\" (sem ele, herda o modelo da sessão).")
    elif sub_type.startswith("auditoria-pre-subida:"):
        out("DENY", f"Auditor e verificador da auditoria-pre-subida vão como worker do Orca (skill delegacao, passo 5): orca-libera.sh --cria ... --command \"claude --agent {sub_type} --settings ~/.claude/agents/somente-leitura.json\" e worker-start --terminal <handle>.")
    elif sub_type not in ("claude-code-guide", "Plan") and SUB_ESCRITA_RE.search(raw_in):
        out("DENY", "Trabalho de escrita/revisão vai como worker do Orca: skill orchestration -> orca orchestration worker-start --spec ... --agent claude --model <id> --effort <nível>. Agent tool só para consulta read-only (Explore, claude-code-guide, Plan).")

if (tool_name == "invoke_subagent" or tc_name == "invoke_subagent") and orca_no_ar():
    args_sub = tc_args if tc_name == "invoke_subagent" else tool_input
    sub_type = str(args_sub.get("TypeName") or "")
    if sub_type != "research" or SUB_ESCRITA_RE.search(json.dumps(args_sub, ensure_ascii=False)):
        out("DENY", "Trabalho de escrita/revisão vai como worker do Orca (skill orchestration -> orca orchestration worker-start). Subagente só para consulta read-only (research).")

# --- Arquivos editados ---
edited = []
if re.fullmatch(r"write_file|edit_file", tc_name, re.I) and isinstance(tc_args.get("Path"), str):
    edited.append(tc_args["Path"])
if re.fullmatch(r"Edit|Write|NotebookEdit|write_file|edit_file|replace", tool_name, re.I):
    for k in ("file_path", "notebook_path", "Path", "path"):
        v = tool_input.get(k)
        if isinstance(v, str) and v:
            edited.append(v)
apply_patch = bool(re.fullmatch(r"(?:functions\.)?apply_patch", tool_name, re.I))
if apply_patch:
    # O patch pode vir em qualquer um destes campos; nenhum deles é comando de shell.
    patch = tool_input.get("input") or tool_input.get("patch") or tool_input.get("command") or data.get("input")
    if isinstance(patch, str):
        for m in re.finditer(r"^\*\*\* (?:Update File|Add File|Delete File|Move to):\s*(.+)$", patch, re.M):
            edited.append(m.group(1).strip())

for p in edited:
    if is_protected(p):
        out("DENY", f"Alteração bloqueada em arquivo protegido ({p}): permissões, hooks e configuração do agent-pool só podem ser alterados pelo usuário.")

def git_root(arquivo):
    d = os.path.dirname(resolve_abs(arquivo))
    while d and not os.path.isdir(d) and d != os.path.dirname(d):
        d = os.path.dirname(d)
    if not d or not os.path.isdir(d):
        return None
    try:
        r = subprocess.run(["git", "-C", d, "rev-parse", "--show-toplevel"], capture_output=True, text=True, timeout=3)
        if r.returncode == 0:
            return r.stdout.strip()
    except Exception:
        pass
    return None

def eh_producao(rel):
    r = rel.replace("\\", "/").lstrip("./")
    low = r.lower()
    if any(low.startswith(p) for p in ("test/", "tests/", "docs/", "doc/", "wiki/")):
        return False
    if any(s in low for s in ("/test/", "/tests/")):
        return False
    if low.endswith((".md", ".txt")) or ".test." in low or ".spec." in low or r.endswith("Test.php"):
        return False
    return True

# --- Faixa rápida (>3 arquivos de produção em sessão coordenadora no Orca) ---
if edited and not confirmado_worker and orca_no_ar():
    for arq in edited:
        raiz = git_root(arq)
        if not raiz:
            continue
        abs_arq = real_safe(resolve_abs(arq))
        raiz_real = real_safe(raiz)
        try:
            rel = os.path.relpath(abs_arq, raiz_real).replace("\\", "/")
        except ValueError:
            continue
        if rel.startswith("..") or not eh_producao(rel):
            continue
        try:
            st = subprocess.run(["git", "-C", raiz, "status", "--porcelain", "-uall"], capture_output=True, text=True, timeout=3)
            if st.returncode == 0:
                prod = set()
                for line in st.stdout.splitlines():
                    if len(line) < 4:
                        continue
                    path_part = line[3:].strip()
                    if " -> " in path_part:
                        path_part = path_part.split(" -> ", 1)[1].strip()
                    path_part = path_part.strip("\"")
                    if path_part and eh_producao(path_part):
                        prod.add(path_part)
                if rel not in prod and len(prod) >= 3:
                    out("DENY", "Fora da faixa rápida (>3 arquivos de produção) em sessão coordenadora no Orca: abra um worktree e despache um worker pelo Orca (skill delegacao).")
        except Exception:
            pass

# --- Guia Laravel (.php em projeto Laravel exige laravel-best-practices e guia de arquitetura) ---
if tp_exists:
    for arq in edited:
        if not arq.lower().endswith(".php"):
            continue
        raiz = git_root(arq)
        if not raiz:
            continue
        comp = os.path.join(raiz, "composer.json")
        if not os.path.isfile(comp):
            continue
        try:
            if "\"laravel/framework\"" not in open(comp, encoding="utf-8", errors="ignore").read():
                continue
        except OSError:
            continue
        faltando = []
        if not re.search(r"\"skill\"\s*:\s*\"([^\":]*:)?laravel-best-practices\"|laravel-best-practices[/\\]+SKILL\.md", tp_text):
            faltando.append("invocar o skill laravel-best-practices")
        guia = None
        for g in ("wiki/arquitetura", "docs/arquitetura", "doc/arquitetura", "wiki/architecture", "docs/architecture", "doc/architecture"):
            if os.path.isdir(os.path.join(raiz, g)):
                guia = g
                break
        if guia:
            pad = guia.replace("/", r"[/\\]+")
            if not re.search(pad + r"[/\\]+", tp_text):
                faltando.append(f"ler o guia de arquitetura {guia}/ (índice e a página do assunto)")
        if faltando:
            out("DENY", "Antes de editar PHP neste projeto: " + " e ".join(faltando) + ". Siga também o CLAUDE.md do projeto (guidelines do Laravel Boost) e os skills de .claude/skills e .ai/skills que tocarem a tarefa.")

# --- Comando shell ---
raw_cmd = None
if tc_name == "run_command":
    raw_cmd = tc_args.get("CommandLine")
elif not edited and not apply_patch:
    raw_cmd = (
        tool_input.get("command")
        if "command" in tool_input
        else tool_input.get("cmd")
        if "cmd" in tool_input
        else data.get("command")
        if "command" in data
        else data.get("cmd")
    )

if isinstance(raw_cmd, list) and all(isinstance(x, str) for x in raw_cmd):
    cmd = raw_cmd[2] if len(raw_cmd) >= 3 and re.fullmatch(r"-(?:l?c|command)", raw_cmd[1], re.I) else " ".join(raw_cmd)
elif isinstance(raw_cmd, str):
    cmd = raw_cmd
else:
    sys.exit(0)

if re.search(r"(^|[^A-Za-z0-9_-])(sed|perl)\s+(-[A-Za-z0-9]*\s+)*-[A-Za-z0-9]*i", cmd):
    out("DENY", "Bulk replace bloqueado (sed -i, perl -i, replace_all): edite uma ocorrência por vez.")

if re.search(r"--model[= ]+[^ ]*fable", cmd, re.I):
    out("DENY", "Fable fora do uso (decisão do usuário): use opus, sonnet ou haiku.")

def strip_heredoc_bodies(text):
    out_l = []
    delim = None
    for line in text.replace("\r\n", "\n").split("\n"):
        if delim is not None:
            if line.strip() == delim:
                delim = None
            continue
        out_l.append(line)
        m = re.search(r"\b(?:cat|tee)\b[^<\n]*<<-?\s*([\"\x27])(\w+)\1", line)
        if m and "|" not in line[m.end():]:
            delim = m.group(2)
    return "\n".join(out_l)

def split_segments(s):
    out_s, cur, quote, subst, i, n = [], [], "", 0, 0, len(s)
    while i < n:
        c = s[i]
        if quote:
            if c == "\\" and quote == "\"" and i + 1 < n:
                cur.append(c + s[i + 1]); i += 2; continue
            if c == quote: quote = ""
            cur.append(c)
        elif c in ("\"", "\x27"):
            quote = c; cur.append(c)
        elif c == "$" and i + 1 < n and s[i + 1] == "(":
            subst += 1; cur.append("$("); i += 2; continue
        elif c == ")" and subst > 0:
            subst -= 1; cur.append(c)
        elif subst == 0 and c in ";\n\r&|" and not (c == "&" and ((i > 0 and s[i - 1] == ">") or (i + 1 < n and s[i + 1] == ">"))):
            if c in "&|" and i + 1 < n and s[i + 1] == c: i += 1
            out_s.append("".join(cur).strip()); cur = []
        else:
            cur.append(c)
        i += 1
    out_s.append("".join(cur).strip())
    return out_s

def words(s):
    out_w, cur, quote, opened, i, n = [], [], "", False, 0, len(s)
    while i < n:
        c = s[i]
        if quote:
            if c == quote: quote = ""
            elif c == "\\" and quote == "\"" and i + 1 < n and s[i + 1] in "\"\\$`":
                cur.append(s[i + 1]); i += 2; continue
            else: cur.append(c)
        elif c in ("\"", "\x27"):
            quote = c; opened = True
        elif c.isspace():
            if cur or opened: out_w.append("".join(cur))
            cur = []; opened = False
        else: cur.append(c)
        i += 1
    if cur or opened: out_w.append("".join(cur))
    return out_w

def substitutions(s):
    no_sq = re.sub(r"\x27[^\x27]*\x27", "\x27\x27", s)
    return [m.group(1) if m.group(1) is not None else m.group(2) for m in re.finditer(r"\$\(([^)]*)\)|`([^`]*)`?", no_sq)]

def exe_base(tok):
    return re.sub(r"\.(?:exe|cmd|bat)$", "", tok.replace("\\", "/").split("/")[-1].lower())

def clean_command(seg):
    toks = [t.lstrip("({` \t\r\n").rstrip(")}` \t\r\n") for t in words(seg)]
    toks = [t for t in toks if t]
    while True:
        idx = 0
        while idx < len(toks) and re.match(r"^[A-Za-z_]\w*=", toks[idx]): idx += 1
        toks = toks[idx:]
        if not toks or exe_base(toks[0]) != "env": break
        toks = toks[1:]
        while toks and toks[0].startswith("-"): toks = toks[1:]
    return toks

def redirect_targets(s):
    out_r, quote, i, n = [], "", 0, len(s)
    while i < n:
        c = s[i]
        if quote:
            if c == "\\" and quote == "\"": i += 2; continue
            if c == quote: quote = ""
            i += 1; continue
        if c in ("\"", "\x27"): quote = c; i += 1; continue
        if c == ">":
            if i + 1 < n and s[i + 1] in (">", "|"): i += 1
            elif i + 1 < n and s[i + 1] == "&":
                if i + 2 < n and s[i + 2].isdigit(): i += 1; continue
                i += 1
            j = i + 1
            while j < n and s[j].isspace(): j += 1
            tok, q = [], ""
            while j < n:
                ch = s[j]
                if q:
                    if ch == q: q = ""
                    else: tok.append(ch)
                elif ch in ("\"", "\x27"): q = ch
                elif ch in ";|&<>" or ch.isspace(): break
                else: tok.append(ch)
                j += 1
            if tok: out_r.append("".join(tok))
            i = j; continue
        i += 1
    return out_r

MUTATORS = {
    "rm", "unlink", "shred", "truncate", "chmod", "chown", "touch", "install", "tee", "ln", "dd",
    "remove-item", "ri", "del", "erase", "clear-content", "clc", "set-content", "sc",
    "out-file", "add-content", "ac", "mv", "move-item", "mi", "ren", "rename-item",
}
INTERPRETERS = re.compile(r"^(?:python[\d.]*|py|node|bun|deno|ruby|php|pwsh|powershell)$")
INLINE_WRITE = re.compile(
    r"\b(?:write|writeFile|writeFileSync|copyFile|copyFileSync|appendFile|appendFileSync|unlink|unlinkSync|rmSync|"
    r"rename|renameSync|replace|truncate|truncateSync|dump|shutil|file_put_contents|chmod|Set-Content|Out-File|"
    r"Add-Content|Remove-Item|Move-Item|Copy-Item|Clear-Content)\b|open\s*\([^)]*,\s*[\"\x27][wa+]",
    re.I,
)
SEARCH_CMDS = re.compile(r"^(?:grep|egrep|fgrep|rg|findstr|select-string)$")
SHELLS = re.compile(r"^(?:bash|sh|zsh|pwsh|powershell)$")

def copy_dests(args):
    for i, a in enumerate(args):
        if (a in ("-t", "--target-directory") or a.lower() == "-destination") and i + 1 < len(args):
            return [args[i + 1]]
        if a.startswith("--target-directory="): return [a.split("=", 1)[1]]
    pos = [a for a in args if a and not a.startswith("-")]
    return [pos[-1]] if len(pos) >= 2 else pos

def inline_candidates(seg):
    found = re.findall(r"(?:~|(?:\$\{?(?:HOME|USERPROFILE)\}?|%USERPROFILE%)|/|[A-Za-z]:[/\\])[^\s\"\x27`;|&<>()]+", seg)
    rel = re.findall(r"\.(?:agents|claude(?:-[^/\s\"\x27`]+)?|codex|gemini)/[^\s\"\x27`;|&<>()]+", seg)
    cands = list(found) + list(rel)
    if re.search(r"\b(?:homedir|expanduser|HOME|USERPROFILE)\b", seg, re.I):
        cands.extend(f"~/{r}" for r in rel)
    return cands

def writes_protected(seg, toks, exe):
    if any(is_protected(a) for a in redirect_targets(seg)): return True
    args = toks[1:]
    non_flags = [a for a in args if a and not a.startswith("-")]
    if exe in MUTATORS:
        targets = [a[3:] for a in args if a.startswith("of=")] if exe == "dd" else non_flags
        if any(is_protected(a) for a in targets): return True
    if exe in ("cp", "copy-item", "cpi") and any(is_protected(a) for a in copy_dests(args)): return True
    if exe in ("sed", "perl") and any(re.match(r"^-[^-]*i", a) or a.startswith("--in-place") for a in args) and any(is_protected(a) for a in non_flags): return True
    if exe == "jq" and any(a in ("-i", "--in-place") for a in args) and any(is_protected(a) for a in non_flags): return True
    if INTERPRETERS.match(exe) and INLINE_WRITE.search(seg) and any(is_protected(a) for a in inline_candidates(seg)): return True
    return False

def check_sql_remoto(seg):
    up = seg.upper()
    s = r"(?:^|[^A-Z0-9_])"
    e = r"(?:[^A-Z0-9_]|$)"
    if not re.search(s + r"(?:MYSQL|MARIADB|PSQL|SQLITE3)" + e, up):
        return None
    if re.search(s + r"(?:ALTER|DROP|TRUNCATE|RENAME|CREATE)\s+[A-Z]", up):
        return "SQL remoto bloqueado: DDL avulso não roda em servidor (no MySQL faz commit implícito, a transação não protege). Schema muda por migration, pelo fluxo normal."
    if re.search(r"<\s*[^\s<\x27\"]+\.SQL|(?:SOURCE|\\.)\s+[^\s]+\.SQL|CAT\s[^|;&]*\.SQL[^|;&]*\||PSQL[^;&|]*\s(?:-F|--FILE)(?:\s|=|$)", up):
        return "SQL remoto bloqueado: SQL vindo de arquivo não é verificável. Escreva o SQL no próprio comando, em transação."
    if not re.search(s + r"(?:UPDATE|DELETE|INSERT|REPLACE|MERGE)\s", up):
        return None
    ensaio = "START TRANSACTION; <alteração>; <SELECT de conferência, ex.: ROW_COUNT() ou RETURNING>; ROLLBACK; — confira o resultado e rode o mesmo comando trocando ROLLBACK por COMMIT"
    if not re.search(s + r"(?:START\s+TRANSACTION|BEGIN)" + e, up):
        return f"SQL remoto bloqueado: alteração fora de transação. Ensaie primeiro: {ensaio}."
    norm_sql = re.sub(r"\s+", " ", up.replace("COMMIT", "ROLLBACK"))
    try:
        ck = subprocess.run(["cksum"], input=norm_sql.encode("utf-8"), capture_output=True, timeout=2)
        chave = ck.stdout.decode("utf-8", "ignore").split()[0] if ck.returncode == 0 else str(abs(hash(norm_sql)))
    except Exception:
        chave = str(abs(hash(norm_sql)))
    dir_ensaio = os.path.join(home, ".cache", "sql-ensaio")
    arq_ensaio = os.path.join(dir_ensaio, chave)
    if re.search(s + r"COMMIT" + e, up):
        if os.path.isfile(arq_ensaio) and (time.time() - os.stat(arq_ensaio).st_mtime) < 1800:
            try: os.remove(arq_ensaio)
            except OSError: pass
            return None
        return f"SQL remoto bloqueado: COMMIT sem ensaio do mesmo SQL nos últimos 30 min. Rode antes: {ensaio}."
    if not re.search(s + r"ROLLBACK" + e, up):
        return f"SQL remoto bloqueado: transação sem fechamento. Use: {ensaio}."
    try:
        os.makedirs(dir_ensaio, exist_ok=True)
        open(arq_ensaio, "a").close()
        os.utime(arq_ensaio, None)
    except OSError:
        pass
    return None

def sub_git(toks):
    # Argumentos do git a partir do subcomando, sem as opções globais.
    i = 1
    while i < len(toks):
        if toks[i] in ("-C", "-c", "--git-dir", "--work-tree", "--namespace"):
            i += 2
        elif toks[i].startswith("-"):
            i += 1
        else:
            return toks[i:]
    return []

def worktree_solto(toks, exe):
    # Mesma regra e mensagens do despacho-orca.sh.
    if exe in ("echo", "printf"):
        return None
    if exe == "git" and sub_git(toks)[:2] == ["worktree", "add"]:
        return "Worktree nasce pelo Orca, não por git worktree add: orca worktree create --parent-worktree path:<coordenador> ou worker-start --worktree new-child (skill delegacao, passo 2)."
    pares = [toks[i:i + 2] for i in range(len(toks))]
    topo = "--worktree=new-top-level" in toks or ["--worktree", "new-top-level"] in pares
    if (["orchestration", "worker-start"] in pares and topo) or ("--no-parent" in toks and (["worktree", "create"] in pares or ["worktree", "set"] in pares)):
        return "Worktree solto (--no-parent, new-top-level) não: use --parent-worktree path:<coordenador> ou worker-start --worktree new-child; se a sessão está em outro repositório, o pai é o checkout principal do repo da tarefa (skill delegacao, passo 2)."
    return None

def is_remote_action(seg, toks, exe):
    if exe in ("ssh", "scp", "rsync", "sftp", "forge") or exe.startswith("forge-"):
        return True
    if exe in ("curl", "invoke-restmethod", "irm") and "forge.laravel.com" in seg.lower():
        return True
    if "forge.laravel.com/api" in seg.lower():
        return True
    if exe == "git":
        return sub_git(toks)[:1] == ["push"]
    if exe == "gh":
        args = [a for a in toks[1:] if not a.startswith("-")]
        return len(args) >= 2 and args[0] == "pr" and args[1] in ("create", "edit", "merge", "close", "comment", "review")
    return False

needs_remote = False
entregas = []

def inspect(text, topo=False):
    global needs_remote
    for seg in split_segments(text):
        for sub in substitutions(seg):
            inspect(sub)
        toks = clean_command(seg)
        if not toks: continue
        exe = exe_base(toks[0])
        if topo and "orchestration" in toks and exe not in ("echo", "printf"):
            entregas.append(words(seg))
        if exe == "agent-pool" and len(toks) >= 3 and toks[1] == "config" and toks[2] == "set":
            out("DENY", "Alteração da configuração do agent-pool bloqueada para agentes: ajuste pelo painel \"Agent Pool\" no Orca ou manualmente no terminal.")
        if writes_protected(seg, toks, exe):
            out("DENY", f"Alteração bloqueada em arquivo protegido ({seg}): permissões, hooks e configuração do agent-pool só podem ser alterados pelo usuário.")
        if SEARCH_CMDS.match(exe):
            continue
        solto = worktree_solto(toks, exe)
        if solto and not confirmado_worker and orca_no_ar():
            out("DENY", solto)
        if exe in ("claude", "claude-team", "agy") and re.search(r"(?:^|\s)(?:-p|--print|--prompt)(?:\s|$)", seg) and "/usage" not in seg:
            if orca_no_ar():
                out("DENY", "Despacho por -p bloqueado: use worker do Orca (skill orchestration), com o papel que o painel Agent Pool der à conta.")
        if exe in ("ssh", "forge") or exe.startswith("forge-"):
            sql_err = check_sql_remoto(seg)
            if sql_err:
                out("DENY", sql_err)
        if SHELLS.match(exe):
            for idx in range(1, len(toks) - 1):
                if re.fullmatch(r"-(?:l?c|command)", toks[idx], re.I):
                    inspect(toks[idx + 1])
                    break
            continue
        if is_remote_action(seg, toks, exe):
            needs_remote = True

inspect(strip_heredoc_bodies(cmd), topo=True)

if needs_remote:
    if tem_transcript_humano and formato in ("agy", "codex"):
        out("ASK", "Ação remota exige aprovação expressa do usuário antes de executar.")
    out("DENY", "Comando remoto bloqueado neste agente: ação em servidor ou push/PR só na sessão principal, com aprovação do usuário por comando.")

# A evidência vem depois de tudo: falha no papel.py não libera o que as outras guardas negam.
for palavras in entregas:
    try: falta = runpy.run_path(os.path.join(sys.argv[2], "papel.py"))["falta_na_entrega"](palavras, cwd, cmd)
    except BaseException: falta = None
    if falta: out("DENY", falta)
' "$formato" "$(dirname "$0")")
    decisao_out=${resultado%%$'\t'*}
    motivo=${resultado#*$'\t'}
    [ -n "$resultado" ] || { decisao_out=""; motivo=""; }
else
    if printf '%s' "$in" | grep -qiE '"model"[[:space:]]*:[[:space:]]*"[^"]*fable|--model[= ]+[^ ]*fable'; then
        decisao_out="DENY"
        motivo="Fable fora do uso (decisão do usuário): use opus, sonnet ou haiku."
    elif printf '%s' "$in" | grep -qE '(^|["'"'"';&|(]|\\n)[[:space:]]*([[:alnum:]_]+=[^[:space:]]*[[:space:]]+)*(ssh|scp|rsync|sftp|forge(-[[:alnum:]_.]+)?)([[:space:]]|\.exe|")' \
        || printf '%s' "$in" | grep -qE 'forge\.laravel\.com/api'; then
        decisao_out="DENY"
        motivo="Comando remoto bloqueado neste agente: ação em servidor só na sessão principal, com aprovação do usuário por comando."
    elif printf '%s' "$in" | grep -qE '"replace_all"[[:space:]]*:[[:space:]]*true' \
        || printf '%s' "$in" | grep -qE '(^|[^[:alnum:]_-])(sed|perl)[[:space:]]+(-[[:alnum:]]*[[:space:]]+)*-[[:alnum:]]*i'; then
        decisao_out="DENY"
        motivo="Bulk replace bloqueado (sed -i, perl -i, replace_all): edite uma ocorrência por vez."
    elif printf '%s' "$in" | grep -qE 'agent-pool(\.cmd)?[[:space:]]+config[[:space:]]+set\b'; then
        decisao_out="DENY"
        motivo="Alteração da configuração do agent-pool bloqueada para agentes: ajuste pelo painel Agent Pool no Orca ou manualmente."
    fi
fi

motivo_json=$(printf '%s' "$motivo" | sed 's/\\/\\\\/g; s/"/\\"/g')

if [ "$formato" = agy ]; then
    if [ "$decisao_out" = "ASK" ]; then
        printf '{"decision":"force_ask","reason":"%s"}\n' "$motivo_json"
    elif [ -n "$motivo" ]; then
        printf '{"decision":"deny","reason":"%s"}\n' "$motivo_json"
    else
        printf '{"decision":"allow"}\n'
    fi
    exit 0
fi
if [ "$formato" = gemini ]; then
    [ -n "$motivo" ] && printf '{"decision":"deny","reason":"%s"}\n' "$motivo_json"
    exit 0
fi
if [ "$formato" = codex ]; then
    if [ "$decisao_out" = "ASK" ]; then
        printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"%s"}}\n' "$motivo_json"
    elif [ -n "$motivo" ]; then
        printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$motivo_json"
    fi
    exit 0
fi
if [ -n "$motivo" ]; then
    echo "$motivo" >&2
    exit 2
fi
exit 0
