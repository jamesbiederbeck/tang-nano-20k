#!/usr/bin/env python3
"""One CSV row of resource use and timing from a nextpnr --report JSON file: LUT4, DFF, BSRAM, MULT18X18, MULT36X36,
fmax (achieved) against the clock constraint that run used, and whether the constraint was met.
usage: report.py label hw.pnr"""
import json, sys
label, path = sys.argv[1], sys.argv[2]
r = json.load(open(path))
u = r["utilization"]
used = lambda k: u.get(k, {}).get("used", 0)
clk, f = next(iter(r["fmax"].items()))
print("%s,%d,%d,%d,%d,%d,%.1f,%.1f,%s" % (label, used("LUT4"), used("DFF"), used("BSRAM"), used("MULT18X18"),
      used("MULT36X36"), f["achieved"], f["constraint"], "met" if f["achieved"] >= f["constraint"] else "NOT MET"))
