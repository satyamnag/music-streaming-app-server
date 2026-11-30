"""Emit migration 045 from one authoritative definition, after validating every
track title against the LIVE tracks table (read-only, anon key).

Why generate the SQL instead of hand-writing it: a single typo in a track title
would silently leave a shelf one track short. The generator refuses to emit the
file unless all 69 titles resolve to exactly one live track each.
"""

import io
import json
import os
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
ENV = os.path.join(REPO, ".env")
OUT_SQL = os.path.join(REPO, "server", "migrations", "045_specials_curated_banners.sql")
OUT_PLAN = os.path.join(HERE, "shelves.json")

# (id, title, subtitle, sort_order, [(track title, position), ...])
BANNERS = [
    ("best-of-bhakti", "Best of Soulful Bhakti",
     "The strongest ten, across every deity", 0, [
         ("Ganapati Namo Namami", 0),
         ("Gajamukha Ganapati", 1),
         ("Daiva Darshanam", 2),
         ("Andala Hamsapai", 3),
         ("Muddu Muddu Maatalatho", 4),
         ("Ravamma Mahalakshmi", 5),
         ("Jayati Jayati", 6),
         ("Bhadradri Ramayya Nidra Levayya", 7),
         ("Shiva Shankara Vinutha", 8),
         ("Haaratulettare Sreeraamuniki", 9),
     ]),
    ("soulful-melodies", "Soulful Melodies",
     "Slow, melodic bhakti for quieter listening", 5, [
         ("Radha Manohara", 0),
         ("Chintalu Maakela", 1),
         ("Ramya Guna Dhama", 2),
         ("Maa Inti Daivama", 3),
         ("Shodasa Suguna Nidhi", 4),
         ("Intitho Raamuni Poolaata", 5),
         ("Raama Raamaa Yanare", 6),
         ("Kausalya Suta Raama", 7),
     ]),
    ("soulful-chanting", "Soulful Chanting",
     "Mantras, stotras and kavachas", 6, [
         ("Ganesh Gayatri Mantra", 0),
         ("Om Vigneshwaraya Namah", 1),
         ("Sri Maha Ganapati", 2),
         ("Gan Gan Ganapati", 3),
         ("Gangadhara Suta", 4),
         ("Durgathi Nashini", 5),
         ("Urvi Jana Posini", 6),
         ("Swarna Kavacha", 7),
     ]),
    ("daiva-namalu", "Daiva Namalu",
     "The Lord's names, sung and repeated", 7, [
         ("Madhava Mukundha", 0),
         ("Veyi Naamaala", 1),
         ("Ramuni Keerthi", 2),
         ("Garuda Vahana", 3),
         ("Ramuniki Jai", 4),
         ("Chakkanaina Demuda!", 5),
         ("Namo Sapthagiri", 6),
         ("Krishna Anare", 7),
     ]),
    ("festive-bhakti", "Festive Bhakti",
     "Utsavam, kalyanam, festival days", 8, [
         ("Dasara Sambaramu", 0),
         ("Srinivasa Kalyana Sambaram", 1),
         ("Nayanaa Nandamu", 2),
         ("Ramuni Mandiram", 3),
         ("Ramudu Vachadu Baala", 4),
         ("Kanaka Durga Teru", 5),
         ("Mangala Manare", 6),
         ("Kalyaanamu Loka Kalyaanamu", 7),
     ]),
    ("sharanagati", "Sharanagati",
     "Songs of surrender and refuge", 9, [
         ("Gopala Baala", 0),
         ("Girija Thanaya", 1),
         ("Tolutha Pada Vandyudu", 2),
         ("Balamante Needayya", 3),
         ("Niluvadu Manasu", 4),
         ("Maya Kadali", 5),
         ("Sukha Madhuvu Kadalilo", 6),
         ("Sharanantini", 7),
     ]),
    ("devi-vaibhavam", "Devi Vaibhavam",
     "Durga, Kanaka Durga and the Devi's glory", 10, [
         ("Jayati Jayati", 0),
         ("Andala Hamsapai", 1),
         ("Raja Rajeshwari", 2),
         ("Ennenno Rupamula", 3),
         ("Durgammaa!", 4),
         ("Shankari Yanare", 5),
         ("Kanaka Swaroopini", 6),
         ("Kanaka Durga Talli", 7),
         ("Kavalini Eleti", 8),
     ]),
    ("venkatesa-vaibhavam", "Venkatesa Vaibhavam",
     "Tirumala, Govinda and Srinivasa", 11, [
         ("Daiva Darshanam", 0),
         ("Srinivasaa!", 1),
         ("Paada Poojalu", 2),
         ("Saati Neekevaru", 3),
         ("Ye Paadamu Thaakaga", 4),
         ("Sharanamayya Neeku", 5),
         ("Narayana!", 6),
         ("Tirumala Narayanaa!", 7),
         ("Tenela Tiyyani", 8),
         ("Kaladu kalatalu Teerchu", 9),
     ]),
]


def esc(s):
    """SQL string-literal escaping. Apostrophes are real: 'The Lord's names'."""
    return s.replace("'", "''")


def load_env(path):
    env = {}
    for line in io.open(path, encoding="utf-8", errors="ignore"):
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        env[k.strip()] = v.strip().strip('"').strip("'")
    return env


def rest(url, key, path):
    req = urllib.request.Request(url + "/rest/v1/" + path,
                                 headers={"apikey": key, "Authorization": "Bearer " + key,
                                          "Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read().decode())


def main():
    env = load_env(ENV)
    url, key = env["SUPABASE_URL"].rstrip("/"), env["SUPABASE_ANON_KEY"]
    rows = rest(url, key, "tracks?select=id,title,status")
    live = {}
    for r in rows:
        live.setdefault(r["title"], []).append(r)

    problems = []
    for sid, _t, _s, _o, tracks in BANNERS:
        for title, _pos in tracks:
            hits = live.get(title, [])
            if len(hits) != 1:
                problems.append("%s: '%s' matched %d rows" % (sid, title, len(hits)))
    ids = [b[0] for b in BANNERS]
    if len(set(ids)) != len(ids):
        problems.append("duplicate shelf ids")
    orders = [b[3] for b in BANNERS]
    if len(set(orders)) != len(orders):
        problems.append("duplicate sort_order")
    if problems:
        raise SystemExit("REFUSING to emit migration:\n  " + "\n  ".join(problems))

    used = [t for b in BANNERS for t, _ in b[4]]
    print("validated: %d shelves, %d slots, %d unique tracks, %d duplicates"
          % (len(BANNERS), len(used), len(set(used)), len(used) - len(set(used))))
    for sid, _t, _s, _o, tracks in BANNERS:
        paid = [t for t, _ in tracks if live[t][0]["status"] == "paid"]
        print("  %-22s %2d tracks  lead-status=%-4s paid-in-shelf=%d %s"
              % (sid, len(tracks), live[tracks[0][0]][0]["status"], len(paid),
                 ("(" + ", ".join(paid) + ")") if paid else ""))

    head = """-- ============================================================
-- MIGRATION: eight curated "Specials" shelves (mood + deity coverage)
-- Run this in the Supabase SQL Editor (Dashboard > SQL Editor) once.
--
-- WHY THIS FILE EXISTS
--   The home Specials carousel is driven entirely by data since 027/029:
--   `specials` holds the shelf, `special_tracks` holds its ordered membership.
--   Today it holds four shelves (soulful-special, ganesh-special,
--   krishna-special, rama-special) with 2-3 tracks each. This adds eight
--   curated shelves whose membership is hand-picked, not keyword-derived.
--
-- WHAT IT TOUCHES
--   INSERT-only. It never updates or deletes an existing row:
--     * `specials`        -> 8 new ids, all absent today
--     * `special_tracks`  -> ordered membership for those 8 ids
--   Existing shelves, their titles, banners, sort_order and tracks are left
--   exactly as they are.
--
-- SAFETY PROPERTIES
--   1. Idempotent. `on conflict ... do nothing` everywhere, so re-running the
--      file changes nothing. It is safe to run twice.
--   2. Fail-closed. Track membership is resolved BY TITLE against `tracks`
--      rather than by pasted UUIDs, and each shelf then asserts its own row
--      count. If any title resolves to zero rows, or a shelf ends up short or
--      long, that shelf raises and the whole script rolls back -- so a typo can
--      never leave a shelf half-filled. Titles are unique in `tracks` today
--      (86 rows, 86 distinct titles, verified before writing this file).
--   3. No keyword leakage. Every shelf is created with match_keywords = false
--      and keywords = '', so its membership is exactly the list below. Nothing
--      arrives by keyword matching, and nothing can silently grow later.
--   4. Visibility. is_hidden = false, so the shelves appear on the next home
--      load. sort_order 0 puts "Best of Soulful Bhakti" first; 5..11 place the
--      rest after the four existing shelves (1..4) without moving them.
--   5. banner_url is deliberately left NULL. A shelf with no banner renders the
--      cover art of its first track (see _buildSpecials in
--      lib/modules/home/sections/specials.dart) -- a complete slide, not a
--      hole. Placeholder 8:3 WebP artwork for all eight ships in
--      docs/specials-banners/ and is attached through the admin panel's
--      "Upload banner" button, which is the only path allowed to write
--      banner_url.
--
-- ROLLBACK: server/migrations/045_specials_curated_banners_rollback.sql
-- ============================================================

begin;

"""

    body = []
    for sid, title, subtitle, order, tracks in BANNERS:
        body.append("-- ------------------------------------------------------------------")
        body.append("-- %s  (%d tracks)" % (title, len(tracks)))
        body.append("-- ------------------------------------------------------------------")
        body.append(
            "insert into public.specials (id, title, subtitle, keywords, match_keywords, sort_order, is_hidden)\n"
            "values ('%s', '%s', '%s', '', false, %d, false)\n"
            "on conflict (id) do nothing;\n"
            % (sid, esc(title), esc(subtitle), order))

        vals = ",\n    ".join("('%s', %d)" % (t.replace("'", "''"), p) for t, p in tracks)
        body.append("""do $$
declare
  sid  constant text := '%s';
  want constant int  := %d;
  got  int;
begin
  insert into public.special_tracks (special_id, track_id, position)
  select sid, t.id, s.pos
  from (values
    %s
  ) as s(title, pos)
  join public.tracks t on t.title = s.title
  on conflict (special_id, track_id) do nothing;

  select count(*) into got
  from public.special_tracks where special_id = sid;

  if got <> want then
    raise exception 'specials-banners: %% expected %% tracks, found %% -- rolling back', sid, want, got;
  end if;
end $$;
""" % (sid, len(tracks), vals))

    tail = """commit;

-- ------------------------------------------------------------------
-- Verify. Expect 8 rows, one per new shelf, with the counts shown.
-- ------------------------------------------------------------------
select s.id,
       s.title,
       s.sort_order,
       s.is_hidden,
       (s.banner_url is null) as banner_is_placeholder,
       count(st.track_id)     as tracks
from public.specials s
left join public.special_tracks st on st.special_id = s.id
group by s.id, s.title, s.sort_order, s.is_hidden, s.banner_url
order by s.sort_order nulls last, s.id;
"""

    io.open(OUT_SQL, "w", encoding="utf-8").write(head + "\n".join(body) + "\n" + tail)
    print("\nwrote", OUT_SQL)

    plan = {
        "generated_from": "live tracks table (read-only)",
        "shelves": [
            {"id": sid, "title": t, "subtitle": s, "sort_order": o,
             "tracks": [{"title": tt, "position": p,
                         "id": live[tt][0]["id"], "status": live[tt][0]["status"]}
                        for tt, p in tracks]}
            for sid, t, s, o, tracks in BANNERS
        ],
    }
    io.open(OUT_PLAN, "w", encoding="utf-8").write(
        json.dumps(plan, indent=1, ensure_ascii=False))
    print("wrote", OUT_PLAN)


if __name__ == "__main__":
    main()
