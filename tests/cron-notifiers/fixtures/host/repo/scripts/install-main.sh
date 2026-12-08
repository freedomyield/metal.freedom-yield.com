#!/usr/bin/env bash
cat > /etc/cron.d/fx-main <<CRON
41 8 * * * cronuser bash ${REPO}/scripts/job.sh
CRON
