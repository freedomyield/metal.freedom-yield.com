#!/usr/bin/env bash
# Stand-in for scripts/external-watch.sh in the render of install-web-host-external-watch.sh (SKIP_SSH_WATCH_SRC): the
# installer's self-test runs it once and needs exit 0 and one line in log/watch.log. It sends nothing.
set -u
here="$(cd "$(dirname "$0")" && pwd -P)"
watch_dir="$(dirname "$here")"
mkdir -p "$watch_dir/log" "$watch_dir/state"
printf 'fresh=PASS p2p=PASS chain=PASS\n' >> "$watch_dir/log/watch.log"
exit 0
