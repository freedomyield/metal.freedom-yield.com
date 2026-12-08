#!/usr/bin/env bash
# type A: the schedule, the user and the script path of the cron line are all variables (rendered values, not a text the tool can read)
X_REL='scripts/cycle-x.sh'
cat > /etc/cron.d/metal-x <<EOF
${X_SCHEDULE} ${cron_user} bash ${REPO}/${X_REL} 2>&1 | logger -t metal-x
EOF
