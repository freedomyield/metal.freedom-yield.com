#!/usr/bin/env bash
# type A: the same script as install-x.sh, through another variable, with a plain schedule
Y_REL='scripts/cycle-x.sh'
cat > /etc/cron.d/metal-y <<EOF
*/5 * * * * root bash ${REPO}/${Y_REL} 2>&1 | logger -t metal-y
EOF
