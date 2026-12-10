#!/usr/bin/env python3
"""Selucid's languages for Moonlight (moonlight-macos-enhanced): the tools around <lang>.lproj/Localizable.strings
in this folder (ko, ja, de, es, zh-Hant; English and Simplified Chinese are Moonlight's own).

  strings_tool.py check  <moonlight source> [lang]  every key of the English and Chinese files has a text in that
                                                 language (default ko) with the same format specifiers and line breaks
  strings_tool.py split  <moonlight source> <dir> <n>   the texts as n JSON files (en_NN.json), for translating
  strings_tool.py checkpart <moonlight source> <dir>/<lang>_NN.json   one translated part against its en_NN.json
  strings_tool.py merge  <moonlight source> <dir> [lang] <lang>_*.json from that folder -> <lang>.lproj/Localizable.strings

The Korean file follows the English one line by line (same comments, same order); keys that only
the Chinese file has come at the end.

ko.lproj/Localizable.strings is the file to edit from now on. "split" and "merge" were for the first
translation (and are for a new Moonlight version with many new texts): "merge" WRITES THE FILE AGAIN
from the JSON parts, so texts fixed by hand in the file since then would be lost.
"""
import glob, json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
LANGS = ["ko", "ja", "de", "es", "zh-Hant"]


def target(lang):
    return os.path.join(HERE, lang + ".lproj", "Localizable.strings")


KO = target("ko")
ESC = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\", "'": "'"}


def unescape(s):
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s):
            d = s[i + 1]
            if d in "Uu" and re.match(r"[0-9a-fA-F]{4}", s[i + 2:i + 6] or ""):
                out.append(chr(int(s[i + 2:i + 6], 16))); i += 6; continue
            out.append(ESC.get(d, d)); i += 2; continue
        out.append(c); i += 1
    return "".join(out)


def escape(s):
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t").replace("\r", "\\r")


LITERAL = r'"((?:[^"\\]|\\.)*)"'
PAIR = re.compile(r"^\s*" + LITERAL + r"\s*=\s*" + LITERAL + r"\s*;\s*(?://.*|/\*.*\*/\s*)?$")


def read(path):
    """[(kind, a, b)]: ('pair', key, value) or ('other', line, None), in file order."""
    items = []
    with open(path, encoding="utf-8") as f:
        for line in f.read().split("\n"):
            m = PAIR.match(line)
            if m:
                items.append(("pair", unescape(m.group(1)), unescape(m.group(2))))
            else:
                items.append(("other", line, None))
    return items


def tables(src):
    mac = os.path.join(src, "Limelight", "macOS")
    en = read(os.path.join(mac, "en.lproj", "Localizable.strings"))
    zh = read(os.path.join(mac, "zh-Hans.lproj", "Localizable.strings"))
    return en, zh


def entries(src):
    """Every key once: (key, english or the key itself, chinese or '', section comment)."""
    en, zh = tables(src)
    zh_map = {a: b for k, a, b in zh if k == "pair"}
    seen, out, section = set(), [], ""
    for kind, a, b in en:
        if kind == "other":
            if a.strip().startswith("/*"):
                section = a.strip()
            continue
        if a in seen:
            continue
        seen.add(a); out.append((a, b, zh_map.get(a, ""), section))
    for kind, a, b in zh:
        if kind == "pair" and a not in seen:
            seen.add(a); out.append((a, a, b, "/* only in the Chinese file: the English text is the key */"))
    return out


SPEC = re.compile(r"%(?:(\d+)\$)?[-+0# ]*\d*(?:\.\d+)?(?:hh|h|ll|l|q|z|t|j)?([@dDiuUxXoOfFeEgGcCsSpaA%])")


def specs(s):
    """Format specifiers, as a sorted list of (position, type); '%%' is left out."""
    found, n = [], 0
    for m in SPEC.finditer(s):
        if m.group(2) == "%":
            continue
        n += 1
        t = m.group(2)
        t = {"i": "d", "D": "d", "U": "u"}.get(t, t)
        full = m.group(0)
        length = "l" if re.search(r"(ll|l|q|z)[a-zA-Z]$", full) else ""
        found.append((int(m.group(1)) if m.group(1) else n, length + t))
    return sorted(found)


POLITE_INFORMAL = re.compile(r"(어요|아요|해요|예요|에요|네요|군요|죠[.?!]?$|거든요|게요|세요\?)")


def problems(key, en, ko, lang="ko"):
    out = []
    if not ko.strip():
        out.append("empty")
    if specs(en) != specs(ko):
        out.append("format specifiers differ: %s vs %s" % (specs(en), specs(ko)))
    if en.count("\n") != ko.count("\n"):
        out.append("line breaks differ")
    if en.endswith("…") != ko.endswith("…") and not ko.endswith("...") and en.endswith("…"):
        out.append("lost the trailing …")
    if lang == "ko" and POLITE_INFORMAL.search(ko):
        out.append("해요체")
    if en.strip() and en[0] == " " and ko[0] != " " or en.endswith(" ") != ko.endswith(" "):
        out.append("leading/trailing space differs")
    return out


def cmd_split(src, folder, n):
    all_ = entries(src)
    ko = {a: b for k, a, b in read(KO) if k == "pair"}
    os.makedirs(folder, exist_ok=True)
    size = -(-len(all_) // n)
    for i in range(n):
        part = all_[i * size:(i + 1) * size]
        with open(os.path.join(folder, "en_%02d.json" % (i + 1)), "w", encoding="utf-8") as f:
            json.dump([{"key": k, "en": e, "zh": z, "ko": ko.get(k, ""), "section": s} for k, e, z, s in part], f, ensure_ascii=False, indent=1)
    print("%d texts in %d files of up to %d" % (len(all_), n, size))


def cmd_checkpart(src, path):
    """One translated part (<lang>_NN.json) against its en_NN.json."""
    name = os.path.basename(path)
    lang, num = name.rsplit("_", 1)
    want = json.load(open(os.path.join(os.path.dirname(path), "en_" + num), encoding="utf-8"))
    got = json.load(open(path, encoding="utf-8"))
    bad = 0
    for e in want:
        if e["key"] not in got:
            print("MISSING  %r" % e["key"]); bad += 1; continue
        for p in problems(e["key"], e["en"], got[e["key"]], lang):
            print("%-8s %r -> %r" % (p, e["en"][:60], got[e["key"]][:60])); bad += 1
    extra = set(got) - {e["key"] for e in want}
    for k in extra:
        print("EXTRA    %r" % k); bad += 1
    print("%s: %d of %d keys, %d problems" % (os.path.basename(path), len(set(got) & {e['key'] for e in want}), len(want), bad))
    return bad


def cmd_merge(src, folder, lang="ko"):
    ko = {}
    for path in sorted(glob.glob(os.path.join(folder, lang + "_*.json"))):
        ko.update(json.load(open(path, encoding="utf-8")))
    en, zh = tables(src)
    lines, seen = [], set()
    for kind, a, b in en:
        if kind == "other":
            lines.append(a); continue
        if a in seen:
            continue
        seen.add(a)
        if a in ko:
            lines.append('"%s" = "%s";' % (escape(a), escape(ko[a])))
    rest = [a for kind, a, b in zh if kind == "pair" and a not in seen and a in ko]
    if rest:
        while lines and not lines[-1].strip():
            lines.pop()
        lines += ["", "/* Keys the English file does not have (its text is the key itself) */"]
        for a in rest:
            if a not in seen:
                seen.add(a); lines.append('"%s" = "%s";' % (escape(a), escape(ko[a])))
    out = target(lang)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w", encoding="utf-8") as f:
        f.write("\n".join(lines).rstrip("\n") + "\n")
    print("wrote %d texts to %s" % (len(seen & set(ko)), out))


def cmd_check(src, lang="ko"):
    path = target(lang)
    ko = {a: b for k, a, b in read(path) if k == "pair"}
    keys = [a for k, a, b in read(path) if k == "pair"]
    bad = 0
    for k in sorted({k for k in keys if keys.count(k) > 1}):
        print("TWICE    %r" % k); bad += 1
    for key, en, zh, _ in entries(src):
        if key not in ko:
            print("MISSING  %r" % key); bad += 1; continue
        for p in problems(key, en, ko[key], lang):
            print("%-8s %r: %r -> %r" % (p, key[:40], en[:60], ko[key][:60])); bad += 1
    print("%s: %d texts, %d problems" % (lang, len(ko), bad))
    return bad


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["split"] and len(a) == 4:
        cmd_split(a[1], a[2], int(a[3]))
    elif a[:1] == ["checkpart"] and len(a) == 3:
        sys.exit(1 if cmd_checkpart(a[1], a[2]) else 0)
    elif a[:1] == ["merge"] and len(a) in (3, 4):
        cmd_merge(*a[1:])
    elif a[:1] == ["check"] and len(a) in (2, 3):
        sys.exit(1 if cmd_check(*a[1:]) else 0)
    else:
        print(__doc__); sys.exit(2)
