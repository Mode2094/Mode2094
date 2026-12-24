#!/usr/bin/env bash
# Phase 15 §2 — build the readable report from the latest evidence.
set -uo pipefail
LATEST=$(ls -t evidence/health-*.json 2>/dev/null | head -1)
[ -z "$LATEST" ] && { echo "no evidence found"; exit 1; }

python3 - "$LATEST" <<'PY'
import json, sys, os, datetime
d = json.load(open(sys.argv[1]))
stamp = d.get("stamp", "unknown")
mode = d.get("mode", "?")
L = []
L.append(f"# SEO monitoring report — {stamp}")
L.append("")
L.append(f"Mode: **{mode}** · Runner: {d.get('runner')} · Site: {d.get('site')}")
L.append("")
L.append("| metric | value |")
L.append("|---|---|")
L.append(f"| sitemap URLs | {d.get('sitemap_urls')} |")
L.append(f"| URLs checked | {d.get('urls_checked')} |")
L.append(f"| non-200 | {d.get('non_200')} |")
L.append(f"| sitemap HTTP | {d.get('sitemap_http')} |")
L.append(f"| robots HTTP | {d.get('robots_http')} |")
L.append(f"| TLS days remaining | {d.get('tls_days_remaining')} |")
L.append(f"| tracking OK | {d.get('tracking_ok')} |")
L.append(f"| verification file HTTP | {d.get('verification_file_http')} |")
L.append(f"| **critical findings** | **{d.get('critical')}** |")
L.append("")
L.append("## Backlinks")
for b in d.get("backlinks", []):
    L.append(f"- {b['domain']}: http={b['http']} link={b['link']}")
L.append("")
bad = d.get("non_200_urls") or []
if bad:
    L.append("## Non-200 URLs")
    for u in bad:
        L.append(f"- `{u}`")
    L.append("")
L.append("---")
L.append(f"*Generated {datetime.datetime.utcnow().strftime('%Y-%m-%d %H:%M UTC')} — private, not published.*")
out = f"reports/report-{stamp}.md"
open(out, "w", encoding="utf-8").write("\n".join(L) + "\n")
open("LATEST_REPORT.md", "w", encoding="utf-8").write("\n".join(L) + "\n")
print("report written:", out)
PY

# monthly rollup: summarise heartbeat history
if [ "${MODE:-}" = "monthly" ] || [ "${1:-}" = "monthly" ]; then
  python3 - <<'PY'
import json, os, datetime
if not os.path.exists("heartbeat.jsonl"): raise SystemExit
runs = [json.loads(l) for l in open("heartbeat.jsonl") if l.strip()]
crit = sum(1 for r in runs if r.get("critical"))
L = ["# Monthly comprehensive growth report", "",
     f"*{datetime.datetime.utcnow().strftime('%Y-%m-%d')}*", "",
     f"- monitoring runs recorded: **{len(runs)}**",
     f"- runs with critical findings: **{crit}**",
     f"- latest sitemap size: **{runs[0].get('sitemap_urls') if runs else 'n/a'}**",
     f"- latest TLS days remaining: **{runs[0].get('tls_days') if runs else 'n/a'}**", "",
     "## Run history (newest first)", "",
     "| stamp | mode | urls | non-200 | critical | tls |",
     "|---|---|---|---|---|---|"]
for r in runs[:40]:
    L.append(f"| {r.get('stamp')} | {r.get('mode')} | {r.get('sitemap_urls')} | {r.get('non_200')} | {r.get('critical')} | {r.get('tls_days')} |")
L += ["", "## Authority (carried baseline)", "",
      "- verified live backlinks: 3 (jordavia.com, modernline-events.com, sanaubar.org)",
      "- earned editorial backlinks: 0",
      "- external authority opportunities catalogued: 147",
      "- Search Console data: see GSC import workflow (manual export)",
      "", "## GEO/AEO", "",
      "- frozen baseline: 540 observations (90 questions x 6 platforms), unchanged",
      "- new observations: DATA UNAVAILABLE until a manual session is performed"]
open("reports/MONTHLY_GROWTH_REPORT.md", "w", encoding="utf-8").write("\n".join(L) + "\n")
print("monthly rollup written")
PY
fi
exit 0
