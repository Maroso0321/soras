#!/usr/bin/env python3
"""Writes one of Selucid's language tables (lang_<name>.swift) from a JSON object {Korean text: translation}.

usage: make_lang_table.py <file.json> <code, e.g. ja or zh-Hans> <Swift name, e.g. jaTexts>
"""
import json, sys

src, code, name = sys.argv[1:4]
texts = json.load(open(src, encoding="utf-8"))
esc = lambda t: t.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t")
file = "lang_" + code.replace("-", "_").lower() + ".swift"
lines = [
    "// %s for Selucid's texts (lang.swift). Keyed by the Korean text as it is written in the code." % code,
    "// tools/check_lang.py (run by build.sh) checks that every T(\"…\") is here and nothing here is left unused.",
    "// Not yet checked by a person who speaks it: listed under the warning in the language menu.",
    "",
    "let %s: [String: String] = [" % name,
]
for k in sorted(texts):
    lines.append('    "%s": "%s",' % (esc(k), esc(texts[k])))
lines.append("]")
open(file, "w", encoding="utf-8").write("\n".join(lines) + "\n")
print("wrote", file, len(texts))
