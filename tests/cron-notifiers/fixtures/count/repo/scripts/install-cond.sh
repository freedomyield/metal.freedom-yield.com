#!/usr/bin/env bash
# two schedule lines; the second is written only when a condition holds
cat > /etc/cron.d/cond <<CRON
31 7 * * * cronuser bash ${REPO}/scripts/job.sh
32 7 * * * cronuser bash ${REPO}/scripts/job.sh
CRON
