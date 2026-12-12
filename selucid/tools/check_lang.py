#!/usr/bin/env python3
"""Selucid's texts in every language (lang.swift): checked on every build.

  - every Korean text in the Swift code goes through T("…")  (a line can opt out with  // lang: keep)
  - every T("…") has its text in each table (lang_en.swift, lang_ja.swift, …), with the same
    %@ / %d / %.1f … (in the same order, or all numbered: %1$@)
  - no table has a text that is no longer used

Only the first is a build error (and a table's text whose %… values differ from the Korean, which could crash).
New texts are written in Korean only for now; a text a table lacks shows in English, or in Korean when English
lacks it too. Those, and texts no longer used, are listed as "later:" lines to translate in one go.

usage: check_lang.py <folder with the .swift files>
"""
import os, re, sys

HANGUL = re.compile(r'[가-힣]')
FORMAT = re.compile(r'%(?:%|(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?(?:@|d|ld|lld|u|lu|f|s|x|X|c))')


def literals(line):
    """(start, end, body) of each string literal on a line (interpolations kept as written), up to a // comment"""
    out, i, n = [], 0, len(line)
    while i < n:
        if line.startswith('//', i):
            break
        if line[i] == '"':
            j = i + 1
            while j < n:
                if line.startswith('\\(', j):
                    j += 2
                    depth = 1
                    while j < n and depth:
                        if line[j] == '"':
                            j += 1
                            while j < n and line[j] != '"':
                                j += 2 if line[j] == '\\' else 1
                        elif line[j] == '(':
                            depth += 1
                        elif line[j] == ')':
                            depth -= 1
                        j += 1
                    continue
                if line[j] == '\\':
                    j += 2
                    continue
                if line[j] == '"':
                    break
                j += 1
            out.append((i, j + 1, line[i + 1:j]))
            i = j + 1
            continue
        i += 1
    return out


def formats(s):
    found = [f for f in FORMAT.findall(s) if f != '%%']
    if any('$' in f for f in found):   # numbered: the order in the text does not matter
        return sorted(re.sub(r'^%\d+\$', '%', f) for f in found)
    return found


def main(folder):
    problems = []
    used = {}
    for name in sorted(os.listdir(folder)):
        if not name.endswith('.swift') or name.startswith('lang_'):
            continue
        for number, line in enumerate(open(os.path.join(folder, name), encoding='utf-8'), 1):
            if line.lstrip().startswith('//'):
                continue
            keep = '// lang: keep' in line
            for start, _, body in literals(line):
                wrapped = line[max(0, start - 2):start] == 'T('
                if wrapped:
                    used.setdefault(body, f'{name}:{number}')
                elif HANGUL.search(body) and not keep:
                    problems.append(f'{name}:{number}: Korean text outside T(…): "{body}"')
    later = []
    tables = sorted(n for n in os.listdir(folder) if n.startswith('lang_') and n.endswith('.swift'))
    counts = []
    for table in tables:
        english = {}
        for number, line in enumerate(open(os.path.join(folder, table), encoding='utf-8'), 1):
            pair = literals(line)
            if len(pair) >= 2:
                if pair[0][2] in english:
                    # (a Swift dictionary literal with the same key twice stops the app as it starts)
                    problems.append(f'{table}:{number}: "{pair[0][2]}" is in the table twice (first at line {english[pair[0][2]][1]}): the app would not start')
                english[pair[0][2]] = (pair[1][2], number)
        for key, where in sorted(used.items(), key=lambda kv: kv[1]):
            if not HANGUL.search(key):
                continue
            if key not in english:
                later.append(f'later: {where}: no text for "{key}" in {table}')
            elif sorted(formats(key)) != sorted(formats(english[key][0])) or \
                    ('$' not in english[key][0] and formats(key) != formats(english[key][0])):
                problems.append(f'{table}:{english[key][1]}: "{key}" and its text differ in %… values')
        for key, (_, number) in english.items():
            if key not in used:
                later.append(f'later: {table}:{number}: "{key}" is not used anywhere')
        counts.append(f'{table[5:-6]} {len(english)}')
    for p in later:
        print(p)
    for p in problems:
        print(p)
    print(f'{len(used)} texts; ' + ', '.join(counts) + f'; {len(later)} to translate later; {len(problems)} problems')
    return 1 if problems else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else '.'))
