"""dragon_ref_dump.py - asks the Production Processor's reference (dragon_nest_ref.py v1.0, beside this file) what it
reads and writes, so test_nest_port.js can hold sf-nest.js to it byte for byte.
    python3 dragon_ref_dump.py nums              numbers on stdin (a JSON list) -> the {codes} num() writes
    python3 dragon_ref_dump.py parts <folder>    every .btdp under <folder> -> what read_part() says of it
    python3 dragon_ref_dump.py nest <spec.json> <out file>    a nest written by nest(), IDs counted up from spec.start
"""
import sys, os, json, itertools
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dragon_nest_ref as R

def main():
    what = sys.argv[1]
    if what == "nums":
        print(json.dumps([R.num(v) for v in json.load(sys.stdin)]))
    elif what == "parts":
        out = {}
        for d, _, fs in sorted(os.walk(sys.argv[2])):
            for f in sorted(fs):
                if not f.endswith(".btdp"): continue
                try:
                    p = R.read_part(os.path.join(d, f))
                    out[f] = dict(name=p["name"], version=p["version"], length=p["length"], qty=p["qty"], machine=p["machine"],
                                  material=p["material"], labelled=p["labelled"], plain=p["plain"],
                                  actions=[len(a) for a in p["actions"]], first=[a[0] for a in p["actions"]])
                except Exception as e:
                    out[f] = dict(error=str(e))
        print(json.dumps(out))
    elif what == "nest":
        spec = json.load(open(sys.argv[2], encoding="utf-8"))
        tick = itertools.count(int(spec["start"]))
        ids = lambda: "{" + R.enc(str(next(tick))) + "}"
        cache = {}
        def part(path):
            if path not in cache: cache[path] = R.read_part(path, key=path)
            return cache[path]
        sticks = [(s[0], [part(p) for p in s[1]]) for s in spec["sticks"]]
        R.write(sys.argv[3], R.nest(spec["name"], spec["date"], sticks, marks=spec.get("marks", True), dead=spec.get("dead", R.DEAD), ids=ids))
        print("written")

main()
