#!/usr/bin/env bash
# Builds the fake web host account home the render of install-web-host-external-watch.sh runs against: a home dir with
# the push wrapper's `__fy_root='<dir>'` line and the validator JSON it points at. $1 = the row's work dir.
set -eu
work_dir="$1"
home_dir="$work_dir/home"
web_root="$work_dir/webroot/api"
rm -rf "$home_dir" "$work_dir/webroot"
mkdir -p "$home_dir/bin" "$web_root"
chmod 755 "$home_dir"
printf '#!/bin/bash\n# wrapper fixture\n__fy_root='"'"'%s'"'"'\n' "$web_root" > "$home_dir/bin/receive-metal-push"
printf '{"observedAt":"%s"}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$web_root/validator.json"
rm -f "$work_dir/crontab.writes"
: > "$work_dir/crontab.writes"
