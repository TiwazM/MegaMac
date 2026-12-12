#!/usr/bin/env python3
"""MegaMac 2026-12-11: condense a tb_lat_trace run (run_lat.sh PASS FROM LEN) into one line per
clock in which something of the miss chain CHANGED, the three clocks interleaved by time:
    python3 lat_events.py <trace file> [first ns] [last ns]
C = CPU clock (23.79 ns), B = bus clock (35.24 ns), S = the SDRAM controller's clock (8.81 ns)."""
import re, sys

f = open(sys.argv[1]).read().split('\n')
t0 = int(sys.argv[2]) if len(sys.argv) > 2 else 0
t1 = int(sys.argv[3]) if len(sys.argv) > 3 else 1 << 60
rows = []
for l in f:
    m = re.match(r"^([CBS]) (\d+)", l)
    if not m: continue
    t = int(m.group(2))
    if t < t0 or t > t1: continue
    rows.append((t, m.group(1), l))
rows.sort(key=lambda r: r[0])

def fields(kind, l):
    d = {}
    if kind == 'C':
        d['pc'] = re.search(r"pc (\w+)", l).group(1)
        d['rd'] = re.search(r"rd req (\d) @(\w+) ack (\d) fast (\d)", l).groups()
        d['mem'] = re.search(r"mem req (\d) wr (\d) @(\w+) ack (\d)", l).groups()
        d['dc'] = re.search(r"dc c_req (\d) cst\s+(\d+) beat (\d) fill_req (\d) ack (\d)", l).groups()
        d['if'] = re.search(r"if req (\d) ack (\d)", l).groups()
        d['isl'] = re.search(r"isl f_req (\d) @(\w+) f_ack (\d)", l).groups()
        d['l2'] = re.search(r"l2 go (\d) look (\d) done (\d) hit (\d) miss (\d) alloc (\d)", l).groups()
        d['q'] = re.search(r"n_go (\d) fill (\d) wp (\d+) rpg_s1 (\w) busy (\d) ack_s (\d)(\d)/(\d)", l).groups()
        d['pf'] = re.search(r"pf req (\d) pend (\d) alloc (\d)", l).groups()
    elif kind == 'B':
        d['b'] = re.search(r"wpg (\w) s0 (\w) s1 (\w) rp (\d+) empty (\d) \| b_fp (\d) b_pf (\d) b_fill (\d) \| fp_req (\d) ack (\d) line (\d) @(\w+) \| ack_tr (\d) pf_tr (\d)", l).groups()
    else:
        d['s'] = re.search(r"st\s+(\d+) rcnt\s+(\d+) p_req (\d) ack (\d) pend (\d) slot (\d) second (\d)", l).groups()
    return d

last = {'C': None, 'B': None, 'S': None}
tstart = rows[0][0] if rows else 0
for t, k, l in rows:
    try:
        d = fields(k, l)
    except AttributeError:
        continue                      # a half-written last line of a run still going
    if last[k] is None:
        ch = d
    else:
        ch = {n: v for n, v in d.items() if last[k].get(n) != v}
    last[k] = d
    if k == 'S':
        # the slot states: only RAS (st 0), a request or ack toggle and the slot flags
        s = d['s']
        if not (s[0] == '0' or 's' in ch and (last.get('S0') is None or last['S0'][2:] != s[2:])):
            last['S0'] = s; continue
        last['S0'] = s
        print("S %7.1f  st %2s rcnt %2s p_req %s ack %s pend %s slot %s second %s" % ((t - tstart) / 23.79, *s))
        continue
    if not ch: continue
    out = []
    for n, v in ch.items():
        if n == 'pc': out.append("pc=%s" % v)
        elif n == 'rd': out.append("rd req=%s@%s ack=%s fast=%s" % v)
        elif n == 'mem': out.append("mem req=%s wr=%s @%s ack=%s" % v)
        elif n == 'dc': out.append("dc c_req=%s cst=%s beat=%s fill_req=%s fill_ack=%s" % v)
        elif n == 'if': out.append("if req=%s ack=%s" % v)
        elif n == 'isl': out.append("isl f_req=%s@%s f_ack=%s" % v)
        elif n == 'l2': out.append("l2 go=%s look=%s done=%s hit=%s miss=%s alloc=%s" % v)
        elif n == 'q': out.append("q n_go=%s fill=%s wp=%s rpg_s1=%s busy=%s ack_s=%s%s/%s" % v)
        elif n == 'pf': out.append("pf req=%s pend=%s alloc=%s" % v)
        elif n == 'b': out.append("wpg=%s s0=%s s1=%s rp=%s empty=%s b_fp=%s b_pf=%s b_fill=%s fp_req=%s fp_ack=%s line=%s @%s ack_tr=%s pf_tr=%s" % v)
    print("%s %7.1f  %s" % (k, (t - tstart) / 23.79, " | ".join(out)))
