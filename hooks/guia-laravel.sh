#!/bin/bash
# PreToolUse (Edit|Write): em projeto Laravel, editar .php exige laravel-best-practices carregado e, se houver, wiki/arquitetura lido na sessão.
in=$(cat)
arquivo=$(printf '%s' "$in" | grep -oE '"file_path"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 | sed -E 's/.*"([^"]*)"$/\1/; s/\\\\/\//g')
case "$arquivo" in *.php) ;; *) exit 0 ;; esac
transcricao=$(printf '%s' "$in" | grep -oE '"transcript_path"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 | sed -E 's/.*"([^"]*)"$/\1/; s/\\\\/\//g')
dir=$(dirname "$arquivo")
while [ ! -d "$dir" ] && [ "$dir" != "/" ] && [ "$dir" != "." ]; do dir=$(dirname "$dir"); done
raiz=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || exit 0
grep -q '"laravel/framework"' "$raiz/composer.json" 2>/dev/null || exit 0
[ -f "$transcricao" ] || exit 0
faltando=""
read -r -d '' PY <<'PYEOF'
import json, re, sys
NOME = r"([^:]*:)?laravel-best-practices"
chamadas, carregados = set(), set()
for linha in open(sys.argv[1], encoding="utf-8", errors="ignore"):
    if "laravel-best-practices" not in linha: continue
    try: blocos = json.loads(linha)["message"]["content"]
    except (ValueError, KeyError, TypeError): continue
    for b in blocos if isinstance(blocos, list) else []:
        if not isinstance(b, dict): continue
        if b.get("type") == "tool_use" and b.get("name") == "Skill" and re.fullmatch(NOME, str(b["input"].get("skill"))):
            chamadas.add(b["id"])
        if b.get("type") == "tool_result" and re.fullmatch("Launching skill: " + NOME, str(b.get("content"))):
            carregados.add(b["tool_use_id"])
sys.exit(not chamadas & carregados)
PYEOF
py=""
for p in python3 python; do "$p" -c '' 2>/dev/null && { py=$p; break; }; done
# Vale o resultado da própria chamada do Skill: skill não instalado também deixa a chamada no histórico, e outra ferramenta pode imprimir a mensagem.
# shortcut: sem Python confere só a mensagem, não a origem; exigir Python se ele virar pré-requisito do plugin.
carregado() {
    grep -qE '"content"[[:space:]]*:[[:space:]]*"Launching skill: ([^":]*:)?laravel-best-practices"' "$transcricao" || return 1
    [ -z "$py" ] || "$py" -I -X utf8 -c "$PY" "$transcricao" 2>/dev/null
}
carregado || faltando="carregar o skill laravel-best-practices (se der Unknown skill, instalar com php artisan boost:install --skills --no-interaction e invocar de novo; ler o arquivo não substitui)"
guia=""
for g in wiki/arquitetura docs/arquitetura doc/arquitetura wiki/architecture docs/architecture doc/architecture; do
    [ -d "$raiz/$g" ] && { guia=$g; break; }
done
if [ -n "$guia" ]; then
    padrao=$(printf '%s' "$guia" | sed 's#/#[/\\\\]+#')
    grep -qE "\"file_path\"[[:space:]]*:[[:space:]]*\"[^\"]*${padrao}[/\\\\]" "$transcricao" \
        || faltando="${faltando:+$faltando e }ler o guia de arquitetura $guia/ (índice e a página do assunto)"
fi
[ -z "$faltando" ] && exit 0
echo "Antes de editar PHP neste projeto: $faltando. Siga também o CLAUDE.md do projeto (guidelines do Laravel Boost) e os skills de .claude/skills e .ai/skills que tocarem a tarefa." >&2
exit 2
