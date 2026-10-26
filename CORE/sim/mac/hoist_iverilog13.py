#!/usr/bin/env python3
"""Make the island's core compile under Icarus 13: run iverilog, read its "declaration
after use" errors, and in the scratch copies (work/rtl/) hoist each such declaration to
module scope right before the statement that first uses it (a `wire x = e;` becomes a
declaration there plus `assign x = e;` at its old place). Repeat until it compiles.
    hoist.py <iverilog command...>
"""
import re, subprocess, sys, os

cmd = sys.argv[1:]
pat_use = re.compile(r"^(\S*work/rtl/\S+?):(\d+): error: Unable to bind wire/reg/memory `(\w+)' in")
pat_decl = re.compile(r"^(\S*work/rtl/\S+?):(\d+):\s+: A symbol with that name was declared here")

def statement_at(lines, i):
    """the full statement starting at line i (0-based) up to the ';'"""
    j = i
    while ';' not in lines[j].split('//')[0]:
        j += 1
    return i, j

def fix(path, use_line, decl_line, name):
    lines = open(path).read().split('\n')
    d0, d1 = statement_at(lines, decl_line - 1)
    stmt = '\n'.join(l.split('//')[0] for l in lines[d0:d1 + 1])
    m = re.match(r"^(\s*)(wire|reg|logic)\s+(signed\s+)?(\[[^\]]+\]\s*)?(.*)$", stmt, re.S)
    if not m:
        sys.exit("cannot parse the declaration of %s at %s:%d: %s" % (name, path, decl_line, stmt[:80]))
    kind, signed, width, rest = m.group(2), m.group(3) or '', (m.group(4) or '').strip(), m.group(5)
    rest = rest.strip().rstrip(';')
    # split the declarator list at top-level commas
    parts, depth, cur = [], 0, ''
    for ch in rest:
        if ch in '([{': depth += 1
        if ch in ')]}': depth -= 1
        if ch == ',' and depth == 0:
            parts.append(cur); cur = ''
        else:
            cur += ch
    parts.append(cur)
    keep, moved_init = [], None
    for p in parts:
        pm = re.match(r"^\s*(\w+)\s*(=\s*(.*))?$", p.strip(), re.S)
        if pm and pm.group(1) == name:
            moved_init = pm.group(3)
        else:
            keep.append(p.strip())
    decl = "%s %s%s%s;" % (kind, signed, (width + ' ') if width else '', name)
    new_old = ''
    if keep:
        new_old = "%s %s%s%s;" % (kind, signed, (width + ' ') if width else '', ', '.join(keep))
    if moved_init is not None:
        new_old = (new_old + '\n' if new_old else '') + "assign %s = %s;" % (name, moved_init.strip())
    lines[d0:d1 + 1] = new_old.split('\n') if new_old else []
    # the first use: walk back to the enclosing module-scope statement (column 0)
    u = use_line - 1
    if d0 < u:
        u -= (d1 - d0 + 1) - (len(new_old.split('\n')) if new_old else 0)
    while u > 0 and (lines[u] == '' or lines[u][0] in ' \t'):
        u -= 1
    lines.insert(u, decl)
    open(path, 'w').write('\n'.join(lines))
    print("hoisted %s in %s (declared at %d, used at %d)" % (name, path, decl_line, use_line))

for it in range(40):
    r = subprocess.run(cmd, capture_output=True, text=True)
    out = (r.stdout + r.stderr).split('\n')
    fixed = False
    seen = set()
    for k, l in enumerate(out):
        m = pat_use.match(l)
        if not m: continue
        path, use_line, name = m.group(1), int(m.group(2)), m.group(3)
        if (path, name) in seen: continue
        for l2 in out[k + 1:k + 3]:
            m2 = pat_decl.match(l2)
            if m2 and m2.group(1) == path:
                seen.add((path, name))
                fix(path, use_line, int(m2.group(2)), name)
                fixed = True
                break
        if fixed: break          # line numbers shift: one fix per iteration
    if not fixed:
        errs = [l for l in out if 'error' in l]
        print("iverilog:", "OK" if r.returncode == 0 else "\n".join(errs[:10]))
        sys.exit(r.returncode)
