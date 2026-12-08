#!/usr/bin/env bash
# type A2: the only job of the line is a command with no script; the failure notice at its end is a frame, not an entry
cat > /etc/cron.d/metal-a <<EOF
*/5 * * * * root { cd /srv; rc=\$?; bash ${REPO}/scripts/notify-cron-rc.sh metal-a "\$rc"; }
EOF
