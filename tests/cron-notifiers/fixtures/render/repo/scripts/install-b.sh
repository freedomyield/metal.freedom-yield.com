#!/usr/bin/env bash
# type A2: a script run through a variable path without `bash` in front, then the failure notice
X_REL='scripts/x.sh'
cat > /etc/cron.d/metal-b <<EOF
*/5 * * * * root { ${REPO}/${X_REL}; rc=\$?; bash ${REPO}/scripts/notify-cron-rc.sh metal-b "\$rc"; }
EOF
