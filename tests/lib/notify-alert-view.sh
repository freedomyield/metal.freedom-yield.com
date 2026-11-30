# shellcheck shell=bash
# tests/lib/notify-alert-view.sh — reads the puts the fake curl recorded (tests/lib/notify-fakes.sh, sourced first)
# back as one line per notice: "<priority word>|<title>|<body>", the shape the old recording stubs wrote.
# The priority word is the English one the caller passed (urgent|high|default|low|min), recovered from the
# "【語】" prefix of the sent title; a title with an unknown prefix is shown as "?|<title>|<body>".
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Reads files in the fake host's temp dir only.

# notify_alert_lines — every recorded put, one notice per "prio|title|body" record (the body may span lines).
notify_alert_lines() {
  local total n title body prio
  total="$(notify_fake_put_count)"
  n=1
  while [ "$n" -le "$total" ]; do
    title="$(notify_fake_put_field "$n" title)"
    body="$(notify_fake_put_field "$n" body)"
    case "$title" in
      '【緊急】'*) prio=urgent; title="${title#【緊急】}" ;;
      '【高】'*) prio=high; title="${title#【高】}" ;;
      '【通常】'*) prio=default; title="${title#【通常】}" ;;
      '【低】'*) prio=low; title="${title#【低】}" ;;
      '【最低】'*) prio=min; title="${title#【最低】}" ;;
      *) prio='?' ;;
    esac
    body="${body%$'\n\n[Uptime] '*}" # the "[Uptime] N%" footer is the route's, not the caller's text
    printf '%s|%s|%s\n' "$prio" "$title" "$body"
    n=$((n + 1))
  done
}
