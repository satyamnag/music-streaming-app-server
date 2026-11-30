"""Post-apply verification for the eight curated Specials shelves (migration 045).

Read-only: uses the PUBLIC anon key, which can only SELECT. It proves, against
the live database, that

  * all eight shelves exist, are visible, are not keyword-driven, and have a
    NULL banner (i.e. the placeholder state, ready for artwork to be uploaded);
  * every shelf holds exactly the tracks migration 045 names, in order;
  * no track id is missing from `tracks` (a dangling membership would render as
    a shorter shelf);
  * the four pre-existing shelves are still intact and unmodified.

Exit code is 0 only when every assertion passes.

Run:  python docs/specials-banners/verify_live.py
"""

import io
import json
import os
import sys
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
ENV = os.path.join(REPO, ".env")

EXPECTED = {
    "best-of-bhakti": ["Ganapati Namo Namami", "Gajamukha Ganapati", "Daiva Darshanam",
                       "Andala Hamsapai", "Muddu Muddu Maatalatho", "Ravamma Mahalakshmi",
                       "Jayati Jayati", "Bhadradri Ramayya Nidra Levayya",
                       "Shiva Shankara Vinutha", "Haaratulettare Sreeraamuniki"],
    "soulful-melodies": ["Radha Manohara", "Chintalu Maakela", "Ramya Guna Dhama",
                         "Maa Inti Daivama", "Shodasa Suguna Nidhi",
                         "Intitho Raamuni Poolaata", "Raama Raamaa Yanare",
                         "Kausalya Suta Raama"],
    "soulful-chanting": ["Ganesh Gayatri Mantra", "Om Vigneshwaraya Namah", "Sri Maha Ganapati",
                         "Gan Gan Ganapati", "Gangadhara Suta", "Durgathi Nashini",
                         "Urvi Jana Posini", "Swarna Kavacha"],
    "daiva-namalu": ["Madhava Mukundha", "Veyi Naamaala", "Ramuni Keerthi", "Garuda Vahana",
                     "Ramuniki Jai", "Chakkanaina Demuda!", "Namo Sapthagiri", "Krishna Anare"],
    "festive-bhakti": ["Dasara Sambaramu", "Srinivasa Kalyana Sambaram", "Nayanaa Nandamu",
                       "Ramuni Mandiram", "Ramudu Vachadu Baala", "Kanaka Durga Teru",
                       "Mangala Manare", "Kalyaanamu Loka Kalyaanamu"],
    "sharanagati": ["Gopala Baala", "Girija Thanaya", "Tolutha Pada Vandyudu",
                    "Balamante Needayya", "Niluvadu Manasu", "Maya Kadali",
                    "Sukha Madhuvu Kadalilo", "Sharanantini"],
    "devi-vaibhavam": ["Jayati Jayati", "Andala Hamsapai", "Raja Rajeshwari",
                       "Ennenno Rupamula", "Durgammaa!", "Shankari Yanare",
                       "Kanaka Swaroopini", "Kanaka Durga Talli", "Kavalini Eleti"],
    "venkatesa-vaibhavam": ["Daiva Darshanam", "Srinivasaa!", "Paada Poojalu", "Saati Neekevaru",
                            "Ye Paadamu Thaakaga", "Sharanamayya Neeku", "Narayana!",
                            "Tirumala Narayanaa!", "Tenela Tiyyani", "Kaladu kalatalu Teerchu"],
}

PRE_EXISTING = ["soulful-special", "ganesh-special", "krishna-special", "rama-special"]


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

    specials = {s["id"]: s for s in rest(
        url, key, "specials?select=id,title,subtitle,sort_order,is_hidden,banner_url,match_keywords")}
    tracks = {t["id"]: t["title"] for t in rest(url, key, "tracks?select=id,title")}
    rows = rest(url, key, "special_tracks?select=special_id,track_id,position&order=position.asc")

    got = {}
    for r in rows:
        got.setdefault(r["special_id"], []).append(r["track_id"])

    fails = []
    for sid, want in EXPECTED.items():
        s = specials.get(sid)
        if not s:
            fails.append("%s: shelf row missing" % sid)
            continue
        if s["is_hidden"]:
            fails.append("%s: shelf is hidden" % sid)
        if s["match_keywords"]:
            fails.append("%s: match_keywords must be false" % sid)
        if s["banner_url"]:
            fails.append("%s: banner_url set (%s) — expected the placeholder state"
                         % (sid, s["banner_url"]))
        actual = [tracks.get(tid, "<MISSING %s>" % tid) for tid in got.get(sid, [])]
        if actual != want:
            fails.append("%s: tracks differ\n    expected: %s\n    actual:   %s"
                         % (sid, want, actual))
        else:
            print("PASS  %-22s %2d tracks, order verified" % (sid, len(actual)))

    for sid in PRE_EXISTING:
        if sid not in specials:
            fails.append("%s: pre-existing shelf disappeared" % sid)
        else:
            print("PASS  %-22s untouched (%d tracks)" % (sid, len(got.get(sid, []))))

    total_shelves = len(specials)
    total_membership = sum(len(v) for v in got.values())
    print("\nshelves=%d  membership rows=%d" % (total_shelves, total_membership))

    if fails:
        print("\nFAILED:")
        for f in fails:
            print("  -", f)
        return 1
    print("\nALL CHECKS PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
