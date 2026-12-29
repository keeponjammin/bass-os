#!/usr/bin/env python3
"""Check that a kernel config differs from dArkOS's only where it should.

    check-config.py BASE NEW FRAGMENT RULES SRCTREE

FRAGMENT is trim.config. Its values must all be in NEW, and nothing else may
change that RULES (check.txt) does not name:

  keep SYMBOL            keeps its value
  keep-tree PATH         so does every symbol the files under PATH use
  follows REGEX          may change along with FRAGMENT
  follows-kconfig PATH   so may every symbol the Kconfig files under PATH define
  allow SYMBOL           may change even though a keep rule names it
"""
import os
import re
import sys

LINE = re.compile(r'^(?:CONFIG_([A-Za-z0-9_]+)=(.*)|# CONFIG_([A-Za-z0-9_]+) is not set)$')
REF = re.compile(r'CONFIG_([A-Z0-9_]+)')
DEF = re.compile(r'^\s*(?:menu)?config\s+([A-Za-z0-9_]+)', re.M)


def parse(path):
    vals = {}
    with open(path, encoding='utf-8', errors='replace') as f:
        for raw in f:
            m = LINE.match(raw.rstrip('\n'))
            if not m:
                continue
            if m.group(1):
                vals[m.group(1)] = m.group(2)
            else:
                vals[m.group(3)] = 'n'
    return vals


def norm(v):
    return 'n' if v is None else v


def files_under(srctree, path):
    full = os.path.join(srctree, path)
    if os.path.isfile(full):
        yield full
        return
    for root, _, names in os.walk(full):
        for name in names:
            yield os.path.join(root, name)


def referenced(srctree, path):
    syms = set()
    for p in files_under(srctree, path):
        if not re.search(r'(\.[ch]|Kconfig[^/]*|Makefile|Kbuild)$', p):
            continue
        with open(p, encoding='utf-8', errors='replace') as f:
            for s in REF.findall(f.read()):
                syms.add(s[:-len('_MODULE')] if s.endswith('_MODULE') else s)
    return syms


def defined(srctree, path):
    syms = set()
    for p in files_under(srctree, path):
        if os.path.basename(p).startswith('Kconfig'):
            with open(p, encoding='utf-8', errors='replace') as f:
                syms.update(DEF.findall(f.read()))
    return syms


def main():
    base_path, new_path, frag_path, rules_path, srctree = sys.argv[1:6]
    base, new, frag = parse(base_path), parse(new_path), parse(frag_path)

    keep, follows_re, follows, allow = set(), [], set(), set()
    with open(rules_path, encoding='utf-8') as f:
        for raw in f:
            line = raw.split('#', 1)[0].strip()
            if not line:
                continue
            kind, arg = line.split(None, 1)
            if kind == 'keep':
                keep.add(arg)
            elif kind == 'keep-tree':
                keep |= referenced(srctree, arg)
            elif kind == 'follows':
                follows_re.append(re.compile('(?:' + arg + r')\Z'))
            elif kind == 'allow':
                allow.add(arg)
            elif kind == 'follows-kconfig':
                follows |= defined(srctree, arg)
            else:
                raise SystemExit(f'{rules_path}: unknown rule {kind}')

    errors = []
    for sym, want in sorted(frag.items()):
        if norm(new.get(sym)) != norm(want):
            errors.append(f'{sym}: trim.config asks for {want}, the config has {norm(new.get(sym))}')

    changed = sorted(s for s in set(base) | set(new) if norm(base.get(s)) != norm(new.get(s)))
    rows = []
    for sym in changed:
        before, after = norm(base.get(sym)), norm(new.get(sym))
        if sym in frag:
            why = 'trim.config'
        elif sym in allow:
            why = 'allowed (check.txt)'
        elif sym in keep:
            why = 'KEPT SYMBOL CHANGED'
            errors.append(f'{sym}: protected by check.txt, changed {before} -> {after}')
        elif sym in follows or any(r.match(sym) for r in follows_re):
            why = 'follows'
        else:
            why = 'UNEXPECTED'
            errors.append(f'{sym}: changed {before} -> {after}, not in trim.config or a follows rule')
        rows.append((sym, before, after, why))

    print(f'# {len(changed)} symbols differ from dArkOS\'s config; '
          f'{sum(1 for r in rows if r[3] == "trim.config")} asked for in trim.config, '
          f'{len(keep)} protected by check.txt')
    for sym, before, after, why in rows:
        print(f'{sym:44} {before:>10} -> {after:<10} {why}')
    if errors:
        print('\n# FAILED')
        for e in errors:
            print(f'ERROR: {e}')
        sys.exit(1)


if __name__ == '__main__':
    main()
