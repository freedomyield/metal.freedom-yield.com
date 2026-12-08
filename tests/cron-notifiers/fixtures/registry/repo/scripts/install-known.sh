#!/usr/bin/env bash
cat > /etc/cron.d/known <<CRON
21 6 * * * cronuser bash ${REPO}/scripts/job.sh
CRON
