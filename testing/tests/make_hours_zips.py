# Zips with a quoted hours file for test_quoted_hours_page.js (21 Dec; QUOTED_HOURS.md v2), as the Outputs project makes them.
# Made-up hours; X-1 and X-2 are the sheets of make_test_zips.py's PROJ-00502.
import json, zipfile, sys, os, copy
out = sys.argv[1]; os.makedirs(out, exist_ok=True)
PNG = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
PDF = "JVBERi0xLjQKMSAwIG9iajw8Pj5lbmRvYmoKJSVFT0YK"
J = "PROJ-00502"
def upload(): return json.dumps({"kind": "shop-floor-work-order", "format": 1, "payload": {"project_id": J, "total_items": 3, "sheets": [
    {"sheet_number": 1, "item_code": "X-1", "qty": 2, "departments": ["sanding"], "extras": [], "arrow": []},
    {"sheet_number": 2, "item_code": "X-2", "qty": 1, "departments": ["sanding"], "extras": [], "arrow": []}]},
  "files": [{"sheet_number": n, "png": PNG, "pdf": PDF} for n in (1, 2)]})
def line(item, codes, wo, quoted, ordered, w=0, c=0, m=0, f=0, a=0, d=0, total=None, lane="Semi-Custom", cat="Tables"):
    return {"pcs_item": item, "item_codes": codes, "lane": lane, "category": cat, "qty_work_order": wo, "qty_quoted": quoted, "qty_ordered": ordered,
            "hours_per_unit": {"wood": w, "caseworks": c, "metal": m, "finish": f, "assembly": a, "delivery": d}, "total_per_unit": round(w + c + m + f + a + d, 4) if total is None else total}
H = {"kind": "shop-floor-quoted-hours", "format": 1, "project_id": J, "source": "PCS PROJ-00502-Test.xlsx", "lines": [
    line("X-1", ["X-1"], 2, 2, 2, w=0.731, m=1.5, f=0.165, a=0.104),                                 # 2 × 2.5 = 5
    line("X-2", ["X-2"], 1, 1, None, w=21.7113, c=18.5, f=5.4155, a=1, lane="Custom", cat="Other"),  # 46.6268
    line("DEL-01", [], None, 1, 1, d=4, lane="Delivery", cat="Delivery")]}                           # 4 → 55.6268 in all
def make(name, hours=None, floor=True, fmt=4, made="2026-12-21T09:00:00-05:00", raw=None, job=J):
    files = []
    if floor: files += [(f"Floor/{J}_upload.json", "upload file", upload().encode()), (f"Floor/{J}_Work_Order.pdf", "work order", b"%PDF-1.4 wo\n")]
    if hours is not None or raw is not None: files.append(("Files/Other/Quoted hours.json", "quoted hours", raw if raw is not None else json.dumps(hours, indent=1).encode()))
    c = {"kind": "shop-floor-zip", "format": fmt, "job": job, "made_at": made, "files": [{"path": p, "what": w, "bytes": len(b)} for p, w, b in files]}
    with zipfile.ZipFile(os.path.join(out, name), "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("contents.json", json.dumps(c)); [z.writestr(p, b) for p, _, b in files]
def but(f): h = copy.deepcopy(H); f(h); return h
make("whole.zip", H)
make("later-same.zip", H, made="2026-12-22T09:00:00-05:00")                                          # a later zip, the same hours
make("changed.zip", but(lambda h: h["lines"][0]["hours_per_unit"].update(metal=2.5) or h["lines"][0].update(total_per_unit=3.5)), made="2026-12-23T09:00:00-05:00")   # 57.6268
make("only-hours.zip", H, floor=False, made="2026-12-24T09:00:00-05:00")
make("older.zip", but(lambda h: h["lines"][0].update(qty_work_order=9)), floor=False, made="2026-12-20T09:00:00-05:00")
make("none.zip")
make("text.zip", but(lambda h: h["lines"][0]["hours_per_unit"].update(wood="0.731")))
make("notjson.zip", raw=b"{ not json")
make("otherjob.zip", but(lambda h: h.update(project_id="PROJ-00517")))
make("nodept.zip", but(lambda h: h["lines"][1]["hours_per_unit"].pop("metal")))
make("newer.zip", but(lambda h: h.update(format=2)))
make("unclear.zip", but(lambda h: (h["lines"][1].update(item_codes=[], qty_work_order=None, total_per_unit=50), h["lines"][0].update(item_codes=["X-1", "X-9"]))), made="2026-12-25T09:00:00-05:00")
