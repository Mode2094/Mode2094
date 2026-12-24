#!/usr/bin/env bash
# Phase 15 §2 — weekly Lighthouse performance capture (GitHub Actions).
set -uo pipefail
mkdir -p reports
npm i -g lighthouse >/dev/null 2>&1 || true
for p in "/" "/work/loop-storefront/" "/insights/software-project-requirements-checklist/" "/en/insights/website-security-assessment-checklist/"; do
  name=$(printf '%s' "$p" | tr '/' '_')
  lighthouse "https://engmohammad.com$p" --only-categories=seo,performance \
    --chrome-flags="--headless --no-sandbox" \
    --output=json --output-path="reports/lh${name}.json" --quiet || true
done
python3 - <<'PY'
import json, glob, os
rows = []
for f in sorted(glob.glob("reports/lh*.json")):
    try:
        d = json.load(open(f))
        c = d.get("categories", {})
        a = d.get("audits", {})
        def num(k):
            try: return a[k]["numericValue"]
            except Exception: return None
        rows.append({"file": os.path.basename(f),
                     "seo": round((c.get("seo", {}).get("score") or 0) * 100),
                     "performance": round((c.get("performance", {}).get("score") or 0) * 100),
                     "cls": num("cumulative-layout-shift"),
                     "lcp_ms": num("largest-contentful-paint")})
    except Exception:
        pass
json.dump(rows, open("reports/lighthouse-summary.json", "w"), indent=2)
print("lighthouse:", json.dumps(rows))
PY
exit 0
