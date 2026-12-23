#!/bin/bash
# PreToolUse (Bash|PowerShell|Edit|Write):
# 1) Bloqueia (exit 2) alterações de agente em agent-pool config set e em arquivos de configuração/hooks/permissões.
# 2) Impõe confirmação (permissionDecision: ask) em ações remotas (ssh/scp/rsync/sftp/forge/git push/gh pr *).
in=$(cat)

py=""
for p in python3 python; do
    command -v "$p" >/dev/null 2>&1 && "$p" -c '' 2>/dev/null && { py=$p; break; }
done

if [ -z "$py" ]; then
    # Fallback mínimo sem Python: protege alvos literais óbvios e pede ask em comando remoto.
    if printf '%s' "$in" | grep -qE '"file_path"[[:space:]]*:[[:space:]]*"[^"]*(settings(\.local)?\.json|\.agents/agent-pool/config\.json|\.agents/bin/agent-pool|\.codex/(hooks\.json|config\.toml)|\.gemini/config/hooks\.json)"'; then
        echo "Alteração bloqueada em arquivo protegido: permissões, hooks e configuração do agent-pool só podem ser alterados pelo usuário." >&2
        exit 2
    fi
    if printf '%s' "$in" | grep -qE 'agent-pool(\.cmd)?[[:space:]]+config[[:space:]]+set\b'; then
        echo "Alteração da configuração do agent-pool bloqueada para agentes: ajuste pelo painel Agent Pool no Orca ou manualmente." >&2
        exit 2
    fi
    exit 0
fi

printf '%s' "$in" | "$py" -I -X utf8 -c '
import json, os, re, subprocess, sys, time

try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)

if not isinstance(data, dict):
    sys.exit(0)

home = os.environ.get("HOME") or os.environ.get("USERPROFILE") or os.path.expanduser("~")
cwd = data.get("cwd") or os.getcwd()
config_dirs = [os.environ["CLAUDE_CONFIG_DIR"]] if os.environ.get("CLAUDE_CONFIG_DIR") else []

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

def resolve_path(raw):
    s = raw.strip().strip("\"\x27")
    s = re.sub(r"^(?:\$\{?(?:HOME|USERPROFILE)\}?|%USERPROFILE%)(?=[\\/]|$)", lambda _: home, s, flags=re.I)
    s = expand_home(s, home)
    if re.match(r"^(?:/|[A-Za-z]:[/\\]|\\\\)", s):
        abs_p = os.path.abspath(s)
    else:
        abs_p = os.path.abspath(os.path.join(cwd, s))
    return norm_cmp(real_safe(abs_p))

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

def block(msg):
    sys.stderr.write(msg + "\n")
    sys.exit(2)

tool_name = str(data.get("tool_name") or "")
tool_input = data.get("tool_input") if isinstance(data.get("tool_input"), dict) else {}

if re.fullmatch(r"Edit|Write|NotebookEdit", tool_name, re.I):
    alvo = tool_input.get("file_path") or tool_input.get("notebook_path")
    if isinstance(alvo, str) and is_protected(alvo):
        block(f"Alteração bloqueada em arquivo protegido ({alvo}): permissões, hooks e configuração do agent-pool só podem ser alterados pelo usuário.")
    sys.exit(0)

if not re.fullmatch(r"(?:functions\.)?(?:Bash|PowerShell)", tool_name, re.I):
    sys.exit(0)

raw_cmd = tool_input.get("command") if "command" in tool_input else tool_input.get("cmd")
if isinstance(raw_cmd, list) and all(isinstance(x, str) for x in raw_cmd):
    cmd = raw_cmd[2] if len(raw_cmd) >= 3 and re.fullmatch(r"-(?:l?c|command)", raw_cmd[1], re.I) else " ".join(raw_cmd)
elif isinstance(raw_cmd, str):
    cmd = raw_cmd
else:
    sys.exit(0)

def strip_heredoc_bodies(text):
    out = []
    delim = None
    for line in text.replace("\r\n", "\n").split("\n"):
        if delim is not None:
            if line.strip() == delim:
                delim = None
            continue
        out.append(line)
        m = re.search(r"\b(?:cat|tee)\b[^<\n]*<<-?\s*([\"\x27])(\w+)\1", line)
        if m and "|" not in line[m.end():]:
            delim = m.group(2)
    return "\n".join(out)

def split_segments(s):
    out = []
    cur = []
    quote = ""
    subst = 0
    i = 0
    n = len(s)
    while i < n:
        c = s[i]
        if quote:
            if c == "\\" and quote == "\"" and i + 1 < n:
                cur.append(c + s[i + 1])
                i += 2
                continue
            if c == quote:
                quote = ""
            cur.append(c)
        elif c in ("\"", "\x27"):
            quote = c
            cur.append(c)
        elif c == "$" and i + 1 < n and s[i + 1] == "(":
            subst += 1
            cur.append("$(")
            i += 2
            continue
        elif c == ")" and subst > 0:
            subst -= 1
            cur.append(c)
        elif subst == 0 and c in ";\n\r&|" and not (c == "&" and ((i > 0 and s[i - 1] == ">") or (i + 1 < n and s[i + 1] == ">"))):
            if c in "&|" and i + 1 < n and s[i + 1] == c:
                i += 1
            out.append("".join(cur).strip())
            cur = []
        else:
            cur.append(c)
        i += 1
    out.append("".join(cur).strip())
    return out

def words(s):
    out = []
    cur = []
    quote = ""
    opened = False
    i = 0
    n = len(s)
    while i < n:
        c = s[i]
        if quote:
            if c == quote:
                quote = ""
            elif c == "\\" and quote == "\"" and i + 1 < n and s[i + 1] in "\"\\$`":
                cur.append(s[i + 1])
                i += 2
                continue
            else:
                cur.append(c)
        elif c in ("\"", "\x27"):
            quote = c
            opened = True
        elif c.isspace():
            if cur or opened:
                out.append("".join(cur))
            cur = []
            opened = False
        else:
            cur.append(c)
        i += 1
    if cur or opened:
        out.append("".join(cur))
    return out

def substitutions(s):
    no_sq = re.sub(r"\x27[^\x27]*\x27", "\x27\x27", s)
    return [m.group(1) if m.group(1) is not None else m.group(2) for m in re.finditer(r"\$\(([^)]*)\)|`([^`]*)`?", no_sq)]

def exe_base(tok):
    name = tok.replace("\\", "/").split("/")[-1].lower()
    return re.sub(r"\.(?:exe|cmd|bat)$", "", name)

def clean_command(seg):
    toks = [t.lstrip("({` \t\r\n").rstrip(")}` \t\r\n") for t in words(seg)]
    toks = [t for t in toks if t]
    while True:
        idx = 0
        while idx < len(toks) and re.match(r"^[A-Za-z_]\w*=", toks[idx]):
            idx += 1
        toks = toks[idx:]
        if not toks or exe_base(toks[0]) != "env":
            break
        toks = toks[1:]
        while toks and toks[0].startswith("-"):
            toks = toks[1:]
    return toks

def redirect_targets(s):
    out = []
    quote = ""
    i = 0
    n = len(s)
    while i < n:
        c = s[i]
        if quote:
            if c == "\\" and quote == "\"":
                i += 2
                continue
            if c == quote:
                quote = ""
            i += 1
            continue
        if c in ("\"", "\x27"):
            quote = c
            i += 1
            continue
        if c == ">":
            if i + 1 < n and s[i + 1] in (">", "|"):
                i += 1
            elif i + 1 < n and s[i + 1] == "&":
                if i + 2 < n and s[i + 2].isdigit():
                    i += 1
                    continue
                i += 1
            j = i + 1
            while j < n and s[j].isspace():
                j += 1
            tok = []
            q = ""
            while j < n:
                ch = s[j]
                if q:
                    if ch == q:
                        q = ""
                    else:
                        tok.append(ch)
                elif ch in ("\"", "\x27"):
                    q = ch
                elif ch in ";|&<>" or ch.isspace():
                    break
                else:
                    tok.append(ch)
                j += 1
            if tok:
                out.append("".join(tok))
            i = j
            continue
        i += 1
    return out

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
        if a.startswith("--target-directory="):
            return [a.split("=", 1)[1]]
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
    if any(is_protected(a) for a in redirect_targets(seg)):
        return True
    args = toks[1:]
    non_flags = [a for a in args if a and not a.startswith("-")]
    if exe in MUTATORS:
        targets = [a[3:] for a in args if a.startswith("of=")] if exe == "dd" else non_flags
        if any(is_protected(a) for a in targets):
            return True
    if exe in ("cp", "copy-item", "cpi"):
        if any(is_protected(a) for a in copy_dests(args)):
            return True
    if exe in ("sed", "perl") and any(re.match(r"^-[^-]*i", a) or a.startswith("--in-place") for a in args):
        if any(is_protected(a) for a in non_flags):
            return True
    if exe == "jq" and any(a in ("-i", "--in-place") for a in args):
        if any(is_protected(a) for a in non_flags):
            return True
    if INTERPRETERS.match(exe) and INLINE_WRITE.search(seg):
        if any(is_protected(a) for a in inline_candidates(seg)):
            return True
    return False

def is_remote_ask(seg, toks, exe):
    if exe in ("ssh", "scp", "rsync", "sftp", "forge") or exe.startswith("forge-"):
        return True
    if exe in ("curl", "invoke-restmethod", "irm") and "forge.laravel.com" in seg.lower():
        return True
    if exe == "git":
        i = 1
        while i < len(toks):
            a = toks[i]
            if a in ("-C", "-c", "--git-dir", "--work-tree", "--namespace"):
                i += 2
                continue
            if a.startswith("-"):
                i += 1
                continue
            return a == "push"
    if exe == "gh":
        args = [a for a in toks[1:] if not a.startswith("-")]
        return len(args) >= 2 and args[0] == "pr" and args[1] in ("create", "edit", "merge", "close", "comment", "review")
    return False

needs_ask = False

def inspect(text):
    global needs_ask
    for seg in split_segments(text):
        for sub in substitutions(seg):
            inspect(sub)
        toks = clean_command(seg)
        if not toks:
            continue
        exe = exe_base(toks[0])
        if exe == "agent-pool" and len(toks) >= 3 and toks[1] == "config" and toks[2] == "set":
            block("Alteração da configuração do agent-pool bloqueada para agentes: ajuste pelo painel \"Agent Pool\" no Orca ou manualmente no terminal.")
        if writes_protected(seg, toks, exe):
            block(f"Alteração bloqueada em arquivo protegido ({seg}): permissões, hooks e configuração do agent-pool só podem ser alterados pelo usuário.")
        if SEARCH_CMDS.match(exe):
            continue
        if SHELLS.match(exe):
            for idx in range(1, len(toks) - 1):
                if re.fullmatch(r"-(?:l?c|command)", toks[idx], re.I):
                    inspect(toks[idx + 1])
                    break
            continue
        if is_remote_ask(seg, toks, exe):
            needs_ask = True

inspect(strip_heredoc_bodies(cmd))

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
    if not (handle and os.environ.get("TERM_PROGRAM") == "Orca"):
        return True
    cmd_orca = os.environ.get("ORCA_CLI_COMMAND") or "orca"
    try:
        st = subprocess.run([cmd_orca, "status", "--json"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=3)
        if st.returncode != 0:
            return True
    except Exception:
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
is_worker = False
if isinstance(tp, str) and tp and os.path.isfile(tp):
    try:
        is_worker = eh_worker_orca(open(tp, encoding="utf-8", errors="ignore").read())
    except OSError:
        pass

if needs_ask:
    if is_worker:
        block("Comando remoto bloqueado em worker do Orca: ação em servidor ou push/PR só na sessão principal, após auditoria e aprovação do usuário.")
    print(json.dumps({
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "ask",
            "permissionDecisionReason": "Ação remota exige aprovação expressa do usuário antes de executar.",
        }
    }))
'
