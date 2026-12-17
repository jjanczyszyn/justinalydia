#!/usr/bin/env bash
# Check the site on CloudFront before and after the DNS switch.
#   scripts/verify.sh                       checks https://justinalydia.com
#   scripts/verify.sh dxxxx.cloudfront.net  checks the CloudFront address (before the switch)
set -uo pipefail
HOST=${1:-justinalydia.com}; BASE="https://$HOST"; FAIL=0
BROWSER='Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 Safari/605.1.15'
code() { curl -s -o /dev/null -w '%{http_code}' -A "$2" "$BASE$1"; }
check() { local got; got=$(code "$1" "$3"); if [ "$got" = "$2" ]; then echo "ok   $2 $1 ($4)"; else echo "FAIL $1 ($4): expected $2, got $got"; FAIL=1; fi; }
check /                                200 "$BROWSER" browser
check /learning/catalan/               200 "$BROWSER" browser
check /learning/mandarin/lesson-16.html 200 "$BROWSER" browser
check /zoom/                           200 "$BROWSER" browser
check /learning/catalan                301 "$BROWSER" "folder redirect"
check /no-such-page                    404 "$BROWSER" "missing page"
check /robots.txt                      200 'GPTBot/1.2' "robots for bots"
check /                                403 'Mozilla/5.0 (compatible; GPTBot/1.2; +https://openai.com/gptbot)' GPTBot
check /learning/                       403 'ClaudeBot/1.0' ClaudeBot
check /                                403 'CCBot/2.0' CCBot
check /                                200 'Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)' Googlebot
check /                                200 'Mozilla/5.0 (compatible; bingbot/2.0; +http://www.bing.com/bingbot.htm)' Bingbot
H=$(curl -sI -A "$BROWSER" "$BASE/")
for h in strict-transport-security content-security-policy x-content-type-options referrer-policy x-frame-options permissions-policy; do
  echo "$H" | grep -qi "^$h:" && echo "ok   header $h" || { echo "FAIL header $h missing"; FAIL=1; }
done
[ "$(curl -s -o /dev/null -w '%{http_code}' "http://$HOST/")" = 301 ] && echo "ok   http redirects to https" || { echo "FAIL http not redirected"; FAIL=1; }
if [ "$HOST" = justinalydia.com ]; then
  L=$(curl -s -o /dev/null -w '%{redirect_url}' -A "$BROWSER" https://www.justinalydia.com/)
  [ "$L" = https://justinalydia.com/ ] && echo "ok   www redirects" || { echo "FAIL www redirect: $L"; FAIL=1; }
fi
exit $FAIL
