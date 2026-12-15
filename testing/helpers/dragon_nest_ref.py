"""dragon_nest_ref.py v1.0 (Dec 14, 2026) - reference code for the Shop Floor System project.

Reads Bend-Tech Dragon part files (.btdp) and writes Dragon nest files (.btnp). No AI, no libraries
beyond Python's own. Port it to whatever the app is written in; the self-test tells you when the port is right.
Spec and evidence: DRAGON_NESTING_HANDOFF.md.  Learned from Dragon CAM 1.17.21.0 saves (Luke Hart, Dec 3-14).

    python3 dragon_nest_ref.py tests            # self-test against the Dragon-saved files in tests/

What it does NOT do: choose which parts go on which stick. That planner is the app's to write (handoff s6);
plan() below is only the stick arithmetic the planner must obey.
"""
import re, itertools, time, os, sys

# ------------------------------------------------------------------ numbers
# Every number in both file types is written as {text}: the decimal string, each character moved up the
# character table, then the whole string reversed. Character i (from 0) of an n-character string moves up
# 1, plus 1 more if it is one of the first two, plus 1 more if it is one of the last two.
def _shifts(n): return [1 + (i < 2) + (i >= n - 2) for i in range(n)]
def enc(val): return "".join(chr(ord(c) + k) for c, k in zip(val, _shifts(len(val))))[::-1]
def dec(code):
    r = code[::-1]
    return "".join(chr(ord(c) - k) for c, k in zip(r, _shifts(len(r))))
def num(v):
    """A length or count: whole numbers bare, the rest with 17 significant digits (enough to give the exact
    value back). Dragon's own files sometimes use fewer digits for the same value; it reads either."""
    v = float(v)
    s = str(int(v)) if v.is_integer() and abs(v) < 1e15 else format(v, ".17g").replace("e", "E")
    return "{" + enc(s) + "}"
def val(line):
    """The decoded text inside {...} on a line. IDs are 18-digit whole numbers: keep them as text,
    never as floating point, or the last digits are lost."""
    return dec(re.search(r"\{(.*)\}", line).group(1))

_tick = itertools.count(int(time.time() * 1e7) + 621355968000000000)
def new_id():
    """Any 18-digit whole number not used elsewhere in the file. Dragon uses a clock count; so does this."""
    return "{" + enc(str(next(_tick))) + "}"

# ------------------------------------------------------------------ the shop's numbers (handoff s5)
FIRST = 0.155     # Dragon trims this off the front of every stick before the first part  (OBSERVED, every nest)
WEB = 0.5         # Dragon's WebSize: lost between one part and the next                   (OBSERVED, every nest)
DEAD = 10.5       # nothing can be cut in the last 10.035" at the chuck; 10.5 for safety   (Luke, Dec 14)
TRIM = 1.0        # taken off every stick length the operator enters, full or cutoff       (Luke, Dec 14)
MIN_PART = 28.0   # shortest piece worth keeping; an office setting                        (Luke, Dec 14)

def usable(entered_length, trim=TRIM): return entered_length - trim
def used(lengths, first=FIRST, web=WEB):
    """Stick consumed from the front edge to the end of the last part."""
    return first + sum(lengths) + web * max(len(lengths) - 1, 0)
def fits(lengths, stick, first=FIRST, web=WEB, dead=DEAD):
    """stick = the length given to Dragon (already less TRIM)."""
    return used(lengths, first, web) + dead <= stick + 1e-9
def tail(lengths, stick, first=FIRST, web=WEB): return stick - used(lengths, first, web)
def tail_class(t, min_part=MIN_PART, first=FIRST, dead=DEAD, trim=TRIM):
    """'stock'  - long enough to go back through the Dragon for a min_part piece (39.655" with the defaults)
       'hand'   - a plain part of min_part or more can be sawn from it by hand
       'waste'  - shorter than anything the shop makes"""
    if t >= min_part + first + dead + trim - 1e-9: return "stock"
    return "hand" if t >= min_part - 1e-9 else "waste"
def plan(count, length, stick, hand_cut_tails=False, saw=0.0, **kw):
    """How many of ONE part come off sticks of ONE length: (sticks, per_stick, from_each_tail, on_last_stick).
    hand_cut_tails: the part is plain and the operator saws more from each tail that is long enough.
    saw: what the saw takes between two hand-cut pieces - no figure from Luke yet, so 0 here."""
    n = 0
    while fits([length] * (n + 1), stick, **kw): n += 1
    if n == 0: raise ValueError(f'a {length}" part does not fit a {stick}" stick')
    extra = int((tail([length] * n, stick) + saw) // (length + saw)) if hand_cut_tails else 0
    sticks = -(-count // (n + extra))
    return sticks, n, extra, count - (sticks - 1) * (n + extra)

# ------------------------------------------------------------------ reading a part
MATERIAL_KEYS = ("MaterialName", "MaterialWidth", "MaterialHeight", "MaterialHeight2", "MaterialCorner",
                 "MaterialWallThick", "MaterialType")

def _text(path_or_bytes):
    b = open(path_or_bytes, "rb").read() if isinstance(path_or_bytes, str) else path_or_bytes
    return b.decode("utf-8-sig").replace("\r\n", "\n")
def _blocks(lines, head):
    """Top-level blocks that start with `head;` - each is its first line plus every indented line after it."""
    out = []; i = 0
    while i < len(lines):
        if lines[i].startswith(head + ";"):
            j = i + 1
            while j < len(lines) and lines[j].startswith(" "): j += 1
            out.append(lines[i:j]); i = j
        else: i += 1
    return out
def _field(lines, key, indent=1):
    p = " " * indent + key + ":"
    return next(l for l in lines if l.startswith(p))[len(p) + 1:]
def _desc(action): return next(l.strip()[len("Description: "):] for l in action if l.strip().startswith("Description:"))
def is_label(action): return _desc(action).startswith("Part ID Text:")
def _path_xs(action):
    """X of every path point of an action (the points under PathItem > Start / End)."""
    xs = []; inpath = False
    for k, l in enumerate(action):
        s = l.strip()
        if s.startswith("PathItem;"): inpath = True
        elif s.startswith(("LeadIn;", "LeadOut;", "BackupItem;")): inpath = False
        elif inpath and s in ("Start;", "End;"): xs.append(float(val(action[k + 1])))
    return xs

def read_part(path_or_bytes, key=None):
    """A .btdp as the nest needs it. `actions` are the part's UserAction blocks, untouched, in cutting order:
    Cut Start, then holes / marks / label strokes in file order, then Cut End (the order Dragon nests them in)."""
    L = _text(path_or_bytes).split("\n")
    if not L[0].startswith("Bend-Tech Dragon Part"): raise ValueError("not a Dragon part file")
    acts = _blocks(L, "UserAction")
    start = [a for a in acts if _desc(a) == "Cut Start"]; end = [a for a in acts if _desc(a) == "Cut End"]
    mid = [a for a in acts if _desc(a) not in ("Cut Start", "Cut End")]
    if len(start) != 1 or len(end) != 1: raise ValueError("a part needs exactly one Cut Start and one Cut End")
    square = all(max(x) - min(x) < 0.001 for x in (_path_xs(start[0]), _path_xs(end[0])))
    name = _field(L, "Name")
    return dict(key=key or name, name=name, version=L[2].split(": ")[1],
                length=float(val(next(l for l in L if l.startswith(" ModelLength:")))),
                qty=int(float(val(next(l for l in L if l.startswith("Quantity:"))))),
                machine=next(l for l in L if l.startswith("Machine:"))[len("Machine: "):],
                material={k: _field(L, k) for k in MATERIAL_KEYS},      # values kept exactly as written
                actions=start + mid + end,
                labelled=any(is_label(a) for a in mid),
                plain=square and all(is_label(a) for a in mid))        # square ends, nothing between but a label

def without_labels(part): return dict(part, actions=[a for a in part["actions"] if not is_label(a)], labelled=False)

# ------------------------------------------------------------------ writing a nest
COLORS = [-16776961, -16744448, -23296, -65536, -16711681, -14774017]     # Dragon's own, in order (OBSERVED)

def header(name, date, part, n_masters, web=WEB, feed=60):
    """The 35 header lines. The material lines are copied from a part file (the wall is called
    MaterialWallThick in a part and MaterialThick in a nest). ColorIndex is the number of different parts in the nest."""
    m = part["material"]
    return ["Bend-Tech Dragon Nesting: DocType:BTF", "Interface: Project Nesting", f"Version: {part['version']}",
            "Comma Format: False", f"Name: {name}", f"Date: {date}", "Revision: ", "Notes: ", f"LastModified: {date}",
            f"MaterialName: {m['MaterialName']}", f"MaterialWidth: {m['MaterialWidth']}",
            f"MaterialThick: {m['MaterialWallThick']}", f"MaterialHeight: {m['MaterialHeight']}",
            f"MaterialHeight2: {m['MaterialHeight2']}", f"MaterialCorner: {m['MaterialCorner']}",
            f"MaterialCorner2: {num(0)}", f"MaterialType: {m['MaterialType']}", "Units: 0", f"StockLength: {num(0)}",
            f"WebSize: {num(web)}", f"CutFeedrate: {num(feed)}", "OverrideFeedrate: False", "IgnoreFirstCut: False",
            "PartialRun: False", "DisableOKtoMove: False", "RepositionPause: False", "QuickRepeat: False",
            f"ColorIndex: {num(n_masters)}", f"MachineName: {part['machine']}", "UseBridges: False", "ProjectManager: ",
            f"SuperID: {num(0)}", "FrontLoad: False", "AllowFlips: False", "PauseEveryCut: False"]

def _as(block, head, indent):
    """A part's `UserAction; [n]` block as an `Action` / `StockAction` block, pushed in `indent` spaces."""
    return [" " * indent + head + block[0][len("UserAction"):]] + [" " * indent + l for l in block[1:]]
def _slide(block, dx):
    """Add dx to every X in the block - path points, lead-ins and the Before / Center / Perp points alike."""
    out = []
    for l in block:
        m = re.match(r"^(\s*)X: \{(.*)\}$", l)
        out.append(f"{m.group(1)}X: {num(float(dec(m.group(2))) + dx)}" if m else l)
    return out
def _stick_name(length): return f"Stick #{int(length) if float(length).is_integer() else length}-1"

def nest(name, date, sticks, marks=True, first=FIRST, web=WEB, dead=DEAD, ids=new_id):
    """sticks: [(stick_length, [part, part, ...]), ...] - parts from read_part(), in cutting order from the
    front of the stick. One material per nest. marks=False leaves every label stroke out (the Mark switch).
    Returns the file text; save it with write()."""
    if not marks: sticks = [(s, [without_labels(p) for p in ps]) for s, ps in sticks]
    parts = [p for _, ps in sticks for p in ps]
    mats = sorted({p["material"]["MaterialName"] for p in parts})      # the Dragon Library entry, by its exact name
    if len(mats) != 1: raise ValueError("a nest is one material; got " + ", ".join(mats))
    out = header(name, date, parts[0], len({p["key"] for p in parts}), web)
    master = {}
    for p in parts:                                        # one MasterPart per different part, first-seen order
        if p["key"] in master: continue
        master[p["key"]] = mid = ids()
        b = [f" ID: {mid}", f" ParentID: {num(1)}", f" Name: {p['name']}", f" StartX: {num(0)}",
             f" Length: {num(p['length'])}", f" DrawColor: {COLORS[(len(master) - 1) % len(COLORS)]}",
             f" NumBends: {num(0)}", " Ordering: 0", " *DesignBackup: "]
        for a in p["actions"]: b += _as(a, "Action", 1)
        out += [f"MasterPart; [{len(b)}]"] + b
    for length, ps in sticks:                              # one StockPiece per stick, even for equal sticks
        if not fits([p["length"] for p in ps], length, first, web, dead):
            raise ValueError(f'parts do not fit the {length}" stick with {dead}" left at the chuck')
        b = [f" ID: {ids()}", f" Name: {_stick_name(length)}", f" TotalLength: {num(length)}", f" Quantity: {num(1)}"]
        x = first
        for p in ps:
            sb = [f"  ID: {ids()}", f"  ParentID: {master[p['key']]}", f"  Name: {p['name']}", f"  StartX: {num(x)}",
                  f"  Length: {num(p['length'])}", "  IsCutBridged: False", f"  RotateAmount: {num(0)}"]
            for a in p["actions"]: sb += _slide(_as(a, "StockAction", 2), x)
            b += [f" StockPart; [{len(sb)}]"] + sb
            x += p["length"] + web
        out += [f"StockPiece; [{len(b)}]"] + b
    return "\r\n".join(out) + "\r\n"

def write(path, text):
    """UTF-8 with a byte-order mark, CRLF line ends - as every file Dragon saves. (Never tried without.)"""
    open(path, "wb").write(b"\xef\xbb\xbf" + text.encode("utf-8"))

# ------------------------------------------------------------------ reading a nest back (for the tests)
def read_nest(path_or_bytes):
    L = _text(path_or_bytes).split("\n")
    i = next(k for k, l in enumerate(L) if l.startswith("MasterPart;"))
    head = L[:i]; masters = {}; sticks = []
    for b in _blocks(L, "MasterPart"):
        acts = [["UserAction" + a[0][len(" Action"):]] + [l[1:] for l in a[1:]] for a in _sub(b, " Action;")]
        masters[val(b[1])] = dict(key=val(b[1]), name=_field(b, "Name"), length=float(val(b[5])), actions=acts,
                                  color=int(_field(b, "DrawColor")))
    for b in _blocks(L, "StockPiece"):
        ps = []
        for sp in _sub(b, " StockPart;"):
            ps.append(dict(master=val(sp[2]), name=_field(sp, "Name", 2), x=float(val(sp[4])), length=float(val(sp[5])),
                           actions=[["UserAction" + a[0][len("  StockAction"):]] + [l[2:] for l in a[1:]]
                                    for a in _sub(sp, "  StockAction;")]))
        sticks.append(dict(name=_field(b, "Name"), length=float(val(b[3])), qty=val(b[4]), parts=ps))
    return head, masters, sticks
def _sub(block, head):
    out = []; i = 1; ind = len(head) - len(head.lstrip())
    while i < len(block):
        if block[i].startswith(head):
            j = i + 1
            while j < len(block) and len(block[j]) - len(block[j].lstrip()) > ind: j += 1
            out.append(block[i:j]); i = j
        else: i += 1
    return out

# ------------------------------------------------------------------ self-test
def _strip_ids(lines): return [re.sub(r"^(\s*)(ID|GroupID|ParentID): \{.*\}$", r"\1\2: {}", l) for l in lines]

def selftest(folder):
    for v in ("0", "1", "12", "5.46875", "0.074700000000000003", "639322661989962434"): assert dec(enc(v)) == v
    assert num(12) == "{54}" and num(0) == "{3}" and num(1) == "{4}" and num(0.5) == "{712}" and num(60) == "{39}"
    # the shop's arithmetic (handoff s5)
    assert fits([12] * 18, 239) and not fits([12] * 19, 239)          # 18 x 12" on a 240" stick entered as 239
    assert abs(used([12, 12, 12.5]) - 37.655) < 1e-9
    assert tail_class(39.655) == "stock" and tail_class(39.6) == "hand" and tail_class(27.9) == "waste"
    assert plan(80, 29, 239) == (12, 7, 0, 3) and plan(80, 29, 239, hand_cut_tails=True) == (10, 7, 1, 8)
    done = ["rules"]
    saved = os.path.join(folder, "dragon_saved"); partdir = os.path.join(folder, "parts")
    for f in sorted(os.listdir(saved)):
        raw = open(os.path.join(saved, f), "rb").read()
        assert raw[:3] == b"\xef\xbb\xbf" and b"\r\n" in raw, f
        lines = _text(raw).split("\n")
        # 1. every {...} Dragon wrote decodes to a number, and num() writes that same number back.
        #    (Dragon's own digits vary - 1.1174 in one place, 0.074700000000000003 in another. Only the value
        #    matters: Dragon opened files written with 17 digits throughout, Dec 7 and Dec 14.)
        for l in lines:
            if re.search(r"^\s*(?!ID|GroupID|ParentID)\w+: \{.*\}$", l):
                assert float(val(num(float(val(l))))) == float(val(l)), (f, l)
        if not f.endswith(".btnp"): continue
        head, masters, sticks = read_nest(raw)
        # 2. Dragon's own layout: first part at FIRST, each next one a part length plus WEB further on,
        #    and every placed part is its master slid along by StartX, nothing else changed.
        #    (Dragon lists the strokes of a two-stroke letter in either order - A, F, H, Y ... - so label
        #    strokes are matched as a set; cuts and holes are matched in order.)
        for s in sticks:
            x = FIRST
            for p in s["parts"]:
                assert abs(p["x"] - x) < 1e-6, (f, p["name"], p["x"], x)
                assert _same_actions([_slide(a_, p["x"]) for a_ in masters[p["master"]]["actions"]], p["actions"]), (f, p["name"])
                x += p["length"] + WEB
        # 3. writing the same layout with nest() gives Dragon's file back: header, masters, sticks, placements
        mat = dict(MaterialName=head[9][14:], MaterialWidth=head[10][15:], MaterialWallThick=head[11][15:],
                   MaterialHeight=head[12][16:], MaterialHeight2=head[13][17:], MaterialCorner=head[14][16:],
                   MaterialType=head[16][14:])
        as_part = {k: dict(m, version=head[2][9:], machine=head[28][13:], material=mat) for k, m in masters.items()}
        mine = nest(head[4][6:], head[5][6:], [(s["length"], [as_part[p["master"]] for p in s["parts"]]) for s in sticks],
                    dead=0)                                   # Luke's test nests were not held to the dead zone
        noflip = lambda ls: [l for l in ls if not l.startswith("AllowFlips")]     # Dragon's say True; we write False
        h2, m2, s2 = read_nest(mine.encode("utf-8"))
        assert noflip(h2) == noflip(head), (f, "header")
        assert [(m["name"], m["length"], m["color"]) for m in m2.values()] == [(m["name"], m["length"], m["color"]) for m in masters.values()]
        assert all(x["actions"] == y["actions"] for x, y in zip(m2.values(), masters.values())), (f, "master actions")
        assert [(x["name"], x["length"], x["qty"]) for x in s2] == [(x["name"], x["length"], x["qty"]) for x in sticks]
        for x, y in zip(s2, sticks):
            assert [(p["name"], round(p["x"], 9), p["length"]) for p in x["parts"]] == [(p["name"], round(p["x"], 9), p["length"]) for p in y["parts"]]
            assert all(_same_actions(p["actions"], q["actions"]) for p, q in zip(x["parts"], y["parts"])), (f, "placed actions")
        if not any(is_label(a_) for m in masters.values() for a_ in m["actions"]):
            a = _strip_ids(noflip(mine.split("\r\n"))); b = _strip_ids(noflip(lines))      # and line for line
            assert len(a) == len(b) and all(x == y or _same_number(x, y) for x, y in zip(a, b)), (f, "lines")
            done.append(f + f": rebuilt line for line ({len(b)} lines, ID numbers aside)")
        else:
            done.append(f + ": rebuilt (label strokes matched as a set)")
    # 4. parts read from .btdp files: what the planner needs from each, and - where one of Dragon's nests
    #    holds the same part - that reading the part file gives Dragon's own master cut list
    known = {}
    for f in sorted(os.listdir(saved)):
        if f.endswith(".btnp"):
            for m in read_nest(os.path.join(saved, f))[1].values(): known.setdefault(m["name"], m)
    for d in (saved, partdir):
        for f in sorted(os.listdir(d)) if os.path.isdir(d) else ():
            if not f.endswith(".btdp"): continue
            p = read_part(os.path.join(d, f))
            note = ""
            if p["name"] in known:
                m = known[p["name"]]
                assert abs(m["length"] - p["length"]) < 1e-9, f
                note = (" = Dragon's master, exact" if _same_actions(p["actions"], m["actions"])
                        else " (Dragon re-drew this part's curves with fewer points when it nested it)")
            done.append(f"{f}: {p['length']:g}\" x{p['qty']}, {p['material']['MaterialName']},"
                        f"{' plain,' if p['plain'] else ''}{' labelled,' if p['labelled'] else ''} {len(p['actions'])} actions{note}")
    return done
def _same_number(x, y, tol=1e-9):
    try: return abs(float(val(x)) - float(val(y))) < tol and x.split("{")[0] == y.split("{")[0]
    except Exception: return False
def _same_block(a, b):
    return len(a) == len(b) and all(x == y or _same_number(x, y) for x, y in zip(_strip_ids(a), _strip_ids(b)))
def _same_actions(A, B):
    """Cuts, holes and layout marks in the same order; label strokes the same set in any order."""
    if len(A) != len(B): return False
    cutA = [a for a in A if not is_label(a)]; cutB = [b for b in B if not is_label(b)]
    if len(cutA) != len(cutB) or not all(_same_block(a, b) for a, b in zip(cutA, cutB)): return False
    left = [b for b in B if is_label(b)]
    for a in (a for a in A if is_label(a)):
        k = next((k for k, b in enumerate(left) if _same_block(a, b)), None)
        if k is None: return False
        left.pop(k)
    return not left

if __name__ == "__main__":
    for line in selftest(sys.argv[1] if len(sys.argv) > 1 else "tests"): print("ok ", line)
    print("dragon_nest_ref selftest ok")
