#!/bin/bash
# PreToolUse dos CLIs despachados sem humano (agy, codex, gemini, kimi, zcode, opencode):
# nega comando remoto, bulk replace, agent-pool config set e escrita em configurações/hooks/permissões protegidas.
# Uso: guarda-externos.sh [exit2|agy|codex|gemini]
formato=${1:-exit2}
in=$(cat)

py=""
for p in python3 python; do
    command -v "$p" >/dev/null 2>&1 && "$p" -c '' 2>/dev/null && { py=$p; break; }
done

motivo=""
if [ -n "$py" ]; then
    motivo=$(printf '%s' "$in" | "$py" -I -c '
import json, os, re, sys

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

# Bulk replace via parâmetro replace_all
if tool_input.get("replace_all") is True or tc_args.get("replace_all") is True:
    print("Bulk replace bloqueado (sed -i, perl -i, replace_all): edite uma ocorrência por vez.")
    sys.exit(0)

# Edição direta de arquivo protegido
edited = []
if re.fullmatch(r"write_file|edit_file", tc_name, re.I) and isinstance(tc_args.get("Path"), str):
    edited.append(tc_args["Path"])
if re.fullmatch(r"Edit|Write|NotebookEdit|write_file|edit_file", tool_name, re.I):
    for k in ("file_path", "notebook_path", "Path", "path"):
        v = tool_input.get(k)
        if isinstance(v, str) and v:
            edited.append(v)
if re.fullmatch(r"(?:functions\.)?apply_patch", tool_name, re.I):
    patch = tool_input.get("input") or tool_input.get("patch") or data.get("input")
    if isinstance(patch, str):
        for m in re.finditer(r"^\*\*\* (?:Update File|Add File|Delete File|Move to):\s*(.+)$", patch, re.M):
            edited.append(m.group(1).strip())

for p in edited:
    if is_protected(p):
        print(f"Alteração bloqueada em arquivo protegido ({p}): permissões, hooks e configuração do agent-pool só podem ser alterados pelo usuário.")
        sys.exit(0)

# Comando shell
raw_cmd = None
if tc_name == "run_command":
    raw_cmd = tc_args.get("CommandLine")
elif not edited:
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
    print("Bulk replace bloqueado (sed -i, perl -i, replace_all): edite uma ocorrência por vez.")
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
    out, cur, quote, subst, i, n = [], [], "", 0, 0, len(s)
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
            out.append("".join(cur).strip()); cur = []
        else:
            cur.append(c)
        i += 1
    out.append("".join(cur).strip())
    return out

def words(s):
    out, cur, quote, opened, i, n = [], [], "", False, 0, len(s)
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
            if cur or opened: out.append("".join(cur))
            cur = []; opened = False
        else: cur.append(c)
        i += 1
    if cur or opened: out.append("".join(cur))
    return out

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
    out, quote, i, n = [], "", 0, len(s)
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
            if tok: out.append("".join(tok))
            i = j; continue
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

def inspect(text):
    for seg in split_segments(text):
        for sub in substitutions(seg):
            r = inspect(sub)
            if r: return r
        toks = clean_command(seg)
        if not toks: continue
        exe = exe_base(toks[0])
        if exe == "agent-pool" and len(toks) >= 3 and toks[1] == "config" and toks[2] == "set":
            return "Alteração da configuração do agent-pool bloqueada para agentes: ajuste pelo painel \"Agent Pool\" no Orca ou manualmente no terminal."
        if writes_protected(seg, toks, exe):
            return f"Alteração bloqueada em arquivo protegido ({seg}): permissões, hooks e configuração do agent-pool só podem ser alterados pelo usuário."
        if SEARCH_CMDS.match(exe):
            continue
        if SHELLS.match(exe):
            for idx in range(1, len(toks) - 1):
                if re.fullmatch(r"-(?:l?c|command)", toks[idx], re.I):
                    r = inspect(toks[idx + 1])
                    if r: return r
                    break
            continue
        if exe in ("ssh", "scp", "rsync", "sftp", "forge") or exe.startswith("forge-") or "forge.laravel.com/api" in seg:
            return "Comando remoto bloqueado neste agente: ação em servidor só na sessão principal, com aprovação do usuário por comando."
    return ""

msg = inspect(strip_heredoc_bodies(cmd))
if msg:
    print(msg)
')
else
    if printf '%s' "$in" | grep -qE '(^|["'"'"';&|(]|\\n)[[:space:]]*([[:alnum:]_]+=[^[:space:]]*[[:space:]]+)*(ssh|scp|rsync|sftp|forge(-[[:alnum:]_.]+)?)([[:space:]]|\.exe|")' \
        || printf '%s' "$in" | grep -qE 'forge\.laravel\.com/api'; then
        motivo="Comando remoto bloqueado neste agente: ação em servidor só na sessão principal, com aprovação do usuário por comando."
    elif printf '%s' "$in" | grep -qE '"replace_all"[[:space:]]*:[[:space:]]*true' \
        || printf '%s' "$in" | grep -qE '(^|[^[:alnum:]_-])(sed|perl)[[:space:]]+(-[[:alnum:]]*[[:space:]]+)*-[[:alnum:]]*i'; then
        motivo="Bulk replace bloqueado (sed -i, perl -i, replace_all): edite uma ocorrência por vez."
    elif printf '%s' "$in" | grep -qE 'agent-pool(\.cmd)?[[:space:]]+config[[:space:]]+set\b'; then
        motivo="Alteração da configuração do agent-pool bloqueada para agentes: ajuste pelo painel Agent Pool no Orca ou manualmente."
    fi
fi

motivo_json=$(printf '%s' "$motivo" | sed 's/\\/\\\\/g; s/"/\\"/g')

if [ "$formato" = agy ]; then
    if [ -n "$motivo" ]; then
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
    [ -n "$motivo" ] && printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$motivo_json"
    exit 0
fi
if [ -n "$motivo" ]; then
    echo "$motivo" >&2
    exit 2
fi
exit 0
