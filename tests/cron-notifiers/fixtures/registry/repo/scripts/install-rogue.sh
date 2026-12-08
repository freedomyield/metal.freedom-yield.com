#!/usr/bin/env bash
# a cron-writing installer nobody registered
cat > /etc/cron.d/rogue <<CRON
22 6 * * * cronuser bash ${REPO}/scripts/job.sh
CRON
