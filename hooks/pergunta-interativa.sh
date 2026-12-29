#!/bin/bash
# Stop (só Claude Code): resposta final com "?" fora de código, citação, tabela, título e link volta uma vez. Não interpreta
# frase. Uma cobrança só (stop_hook_active); sem python ou com entrada ilegível, libera.
# shellcheck disable=SC2016  # as crases são do Python, não do shell
codigo='
import json, re, sys
d = json.load(sys.stdin)
texto = d.get("last_assistant_message")
if d.get("stop_hook_active") or not isinstance(texto, str):
    sys.exit()

linhas, cerca = [], ""
for linha in texto.split("\n"):
    l, fica = linha.strip(), ""
    if cerca:
        if l.startswith(cerca): cerca = ""
    else:
        # O marcador de lista (um ou vários) sai antes de olhar a estrutura da linha.
        l = re.sub(r"^(?:(?:[-*+]|\d+[.)])[ \t]+)+", "", l)
        if m := re.match(r"(`{3,})[^`]*$|(~{3,})", l):
            cerca = m[1] or m[2]
        elif not re.match(r">|\||#{1,6}\s", l):
            fica = re.sub(r"`[^`]*`", " ", l)
    linhas.append(fica)
texto = re.sub(r"\[[^][]*\]\((?:[^()\s]|\([^()\s]*\))*\)", " ", "\n".join(linhas))  # texto e endereço do link
# Endereço solto sai; o "?" que o segue é da frase.
texto = re.sub(r"\S+", lambda m: m[0] if "://" not in m[0] else "?" if m[0].rstrip(").,;:!>*_").endswith("?") else " ", texto)
# Aspas não atravessam parágrafo; excluir a abertura da classe evita custo quadrático.
if any("?" in re.sub(r"\"[^\"]*\"|“[^“”]*”|«[^«»]*»", " ", p) for p in re.split(r"\n\s*\n", texto)):
    print(json.dumps({"decision": "block", "reason":
        "A resposta tem pergunta em texto. Se é pergunta ao dono, faça-a agora com AskUserQuestion (contexto; comando, alvo e efeito se for "
        "ação remota; opções; a recomendada marcada); worker do Orca usa o ask do preâmbulo. Se não é pergunta a ele, reescreva o trecho como "
        "afirmação. Não repita o resto do texto."}, ensure_ascii=False))
'
in=$(cat)
for p in python3 python; do
    command -v "$p" >/dev/null 2>&1 || continue
    # No Windows, python3 pode ser o atalho da loja: se falhar, tenta o próximo.
    printf '%s' "$in" | "$p" -I -X utf8 -c "$codigo" 2>/dev/null && break
done
exit 0
