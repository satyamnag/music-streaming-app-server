"""Structural lint for the generated migration — no database needed.

Checks the properties that make 045 safe to paste:
  * balanced do $$ ... end $$; blocks
  * one shelf insert and one membership insert per shelf
  * every declared `want := N` matches the number of VALUES rows in that block
  * every VALUES title appears in the plan JSON, and vice versa
  * no unbalanced single quotes on any line that carries a title literal
"""

import io
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
SQL = os.path.join(REPO, "server", "migrations", "045_specials_curated_banners.sql")
PLAN = os.path.join(HERE, "shelves.json")

sql = io.open(SQL, encoding="utf-8").read()
plan = json.load(io.open(PLAN, encoding="utf-8"))

fails = []
do_open = len(re.findall(r"do \$\$", sql))
do_close = len(re.findall(r"end \$\$;", sql))
if do_open != do_close or do_open != 8:
    fails.append("do blocks: %d open / %d close (want 8/8)" % (do_open, do_close))

shelf_inserts = re.findall(r"insert into public\.specials \(id, title, subtitle", sql)
if len(shelf_inserts) != 8:
    fails.append("specials inserts: %d (want 8)" % len(shelf_inserts))

if sql.count("\nbegin;") + sql.count("begin;") < 1:
    fails.append("missing begin;")
if "commit;" not in sql:
    fails.append("missing commit;")
if not re.search(r"^\s*raise exception", sql, re.M):
    fails.append("no fail-closed guard found")

# per-block analysis
blocks = re.split(r"do \$\$", sql)[1:]
total_values = 0
seen_titles = []
for i, b in enumerate(blocks):
    body = b.split("end $$;")[0]
    sid = re.search(r"sid\s+constant text :=\s+'([^']+)'", body)
    want = re.search(r"want constant int\s*:=\s*(\d+)", body)
    rows = re.findall(r"\(\s*'((?:[^']|'')*)'\s*,\s*\d+\s*\)", body)
    if not sid or not want:
        fails.append("block %d: missing sid/want declaration" % (i + 1))
        continue
    if int(want.group(1)) != len(rows):
        fails.append("block %s: want=%s but %d VALUES rows"
                     % (sid.group(1), want.group(1), len(rows)))
    expected = [t["title"] for t in next(s for s in plan["shelves"] if s["id"] == sid.group(1))["tracks"]]
    if rows != expected:
        fails.append("block %s: VALUES differ from plan\n  sql:  %s\n  plan: %s"
                     % (sid.group(1), rows, expected))
    total_values += len(rows)
    seen_titles.extend(rows)

plan_titles = [t["title"] for s in plan["shelves"] for t in s["tracks"]]
if total_values != len(plan_titles):
    fails.append("VALUES total %d != plan total %d" % (total_values, len(plan_titles)))
if sorted(seen_titles) != sorted(plan_titles):
    fails.append("title set mismatch between SQL and plan")

# quote balance on title lines
for n, line in enumerate(sql.splitlines(), 1):
    if "public.special_tracks" in line or "values (" in line or re.match(r"\s*\('.*'\)", line):
        if line.count("'") % 2:
            fails.append("line %d: odd number of single quotes: %s" % (n, line.strip()))

print("do blocks:      %d / %d" % (do_open, do_close))
print("shelves:        %d inserts, %d membership blocks" % (len(shelf_inserts), len(blocks)))
print("membership:     %d VALUES rows across 8 blocks" % total_values)
print("distinct tracks represented:", len(set(seen_titles)), "of", len(plan_titles), "slots")
print()
if fails:
    print("LINT FAILED")
    for f in fails:
        print("  -", f)
    sys.exit(1)
print("LINT PASSED")
