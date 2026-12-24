#!/usr/bin/env bash
# Phase 15 §2 — monitoring core (runs on GitHub Actions).
# Read-only against production; writes evidence into the PRIVATE repo.
set -uo pipefail
MODE="${1:-daily}"
SITE="https://engmohammad.com"
STAMP="$(date -u +%Y%m%d-%H%M%S)"
mkdir -p evidence reports

echo "== phase15 monitor mode=$MODE stamp=$STAMP =="

curl -s --max-time 30 "$SITE/sitemap.xml" \
  | grep -oE '<loc>[^<]+</loc>' | sed 's|<loc>||;s|</loc>||' > /tmp/urls.txt
TOTAL=$(wc -l < /tmp/urls.txt | tr -d ' ')

if [ "$MODE" = "weekly" ]; then
  awk 'NR % 10 == 1' /tmp/urls.txt > /tmp/check.txt
else
  cp /tmp/urls.txt /tmp/check.txt
fi
CHECKED=$(wc -l < /tmp/check.txt | tr -d ' ')

NON200=0
: > /tmp/bad.txt
while IFS= read -r u; do
  c=$(curl -s -o /dev/null -w '%{http_code}' -L --max-time 20 "$u" || echo 000)
  if [ "$c" != "200" ]; then NON200=$((NON200+1)); echo "$c $u" >> /tmp/bad.txt; fi
done < /tmp/check.txt

SM=$(curl -s -o /dev/null -w '%{http_code}' -L --max-time 20 "$SITE/sitemap.xml" || echo 000)
RB=$(curl -s -o /dev/null -w '%{http_code}' -L --max-time 20 "$SITE/robots.txt" || echo 000)

TLS_END=$(echo | openssl s_client -servername engmohammad.com -connect engmohammad.com:443 2>/dev/null \
  | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)
TLS_DAYS="null"
python3 -c "
import datetime,sys
try:
    e=datetime.datetime.strptime('''${TLS_END}'''.strip(),'%b %d %H:%M:%S %Y %Z')
    print((e-datetime.datetime.utcnow()).days)
except Exception:
    print('null')" > /tmp/tls.txt 2>/dev/null
TLS_DAYS=$(cat /tmp/tls.txt)

TJ=$(curl -s -L --max-time 20 "$SITE/tracking.js" || true)
TRACK=1
for ev in whatsapp_contact_click phone_contact_click email_contact_click AW-11009543436; do
  printf '%s' "$TJ" | grep -q "$ev" || TRACK=0
done

VF=$(curl -s -o /dev/null -w '%{http_code}' -L --max-time 20 "$SITE/google4eaebbf44a01968a.html" || echo 000)

# backlink monitoring
BL_JSON="["
FIRST=1
BL_MISSING=0
for pair in \
  "jordavia.com|https://jordavia.com/" \
  "modernline-events.com|https://modernline-events.com/" \
  "sanaubar.org|https://sanaubar.org/"; do
  d="${pair%%|*}"; u="${pair##*|}"
  # Fetch to a FILE (avoids the SIGPIPE/pipefail race that `printf | grep -q`
  # hits on large pages: grep -q exits early -> printf dies with 141 -> pipefail
  # makes the pipeline non-zero and the link is misreported as absent).
  # Retry on a non-200 status too: the upstream HTML cache occasionally answers
  # 202/5xx transiently, which must not be reported as a lost backlink.
  bodyfile="/tmp/p15bl.html"
  c=000
  for attempt in 1 2 3 4 5; do
    c=$(curl -s -o "$bodyfile" -w '%{http_code}' -L --max-time 40 "$u" || echo 000)
    [ "$c" = "200" ] && [ -s "$bodyfile" ] && break
    sleep 3
  done
  if [ "$c" = "200" ] && grep -qiF "engmohammad.com" "$bodyfile"; then
    LINK=present
  else
    LINK=absent; BL_MISSING=$((BL_MISSING+1))
  fi
  echo "  fetched $(wc -c < "$bodyfile" 2>/dev/null || echo 0) bytes from $d (http=$c)"
  [ "$FIRST" = 0 ] && BL_JSON="$BL_JSON,"
  BL_JSON="$BL_JSON{\"domain\":\"$d\",\"http\":$c,\"link\":\"$LINK\"}"
  FIRST=0
  echo "backlink $d http=$c link=$LINK"
done
BL_JSON="$BL_JSON]"

CRIT=0
[ "$NON200" -gt 0 ] && CRIT=$((CRIT+1))
[ "$SM" != "200" ] && CRIT=$((CRIT+1))
[ "$RB" != "200" ] && CRIT=$((CRIT+1))
[ "$TRACK" != "1" ] && CRIT=$((CRIT+1))
[ "$VF" != "200" ] && CRIT=$((CRIT+1))
[ "$BL_MISSING" -gt 0 ] && CRIT=$((CRIT+1))
if [ "$TLS_DAYS" != "null" ] && [ "$TLS_DAYS" -lt 14 ] 2>/dev/null; then CRIT=$((CRIT+1)); fi

BAD_JSON=$(awk '{printf "%s\"%s\"", (NR>1?",":""), $0}' /tmp/bad.txt)

cat > "evidence/health-$STAMP.json" <<JSON
{
  "mode": "$MODE",
  "stamp": "$STAMP",
  "site": "$SITE",
  "runner": "${GITHUB_RUN_NUMBER:-local}",
  "sitemap_urls": $TOTAL,
  "urls_checked": $CHECKED,
  "non_200": $NON200,
  "sitemap_http": $SM,
  "robots_http": $RB,
  "tls_end": "${TLS_END:-unknown}",
  "tls_days_remaining": $TLS_DAYS,
  "tracking_ok": $TRACK,
  "verification_file_http": $VF,
  "critical": $CRIT,
  "backlinks": $BL_JSON,
  "non_200_urls": [$BAD_JSON]
}
JSON

# rolling heartbeat (newest first, cap 200)
python3 - "$STAMP" "$MODE" "$TOTAL" "$NON200" "$CRIT" "$TLS_DAYS" "$TRACK" <<'PY'
import json, os, sys
stamp, mode, total, non200, crit, tls, track = sys.argv[1:8]
line = {"stamp": stamp, "mode": mode, "sitemap_urls": int(total), "non_200": int(non200),
        "critical": int(crit), "tls_days": (None if tls == "null" else int(tls)),
        "tracking_ok": int(track), "runner": os.environ.get("GITHUB_RUN_NUMBER", "local")}
prev = [l for l in (open("heartbeat.jsonl").read().splitlines() if os.path.exists("heartbeat.jsonl") else []) if l.strip()]
open("heartbeat.jsonl", "w").write(json.dumps(line) + "\n" + "\n".join(prev[:199]) + "\n")
print("heartbeat:", json.dumps(line))
PY

echo "=== SUMMARY mode=$MODE urls=$TOTAL checked=$CHECKED non200=$NON200 sm=$SM rb=$RB tls=$TLS_DAYS track=$TRACK crit=$CRIT ==="
if [ -n "${GITHUB_ENV:-}" ]; then
  { echo "critical=$CRIT"; echo "stamp=$STAMP"; echo "mode=$MODE"; } >> "$GITHUB_ENV"
fi
[ "$CRIT" -gt 0 ] && exit 0   # report, do not fail here; the workflow step surfaces criticals
exit 0
