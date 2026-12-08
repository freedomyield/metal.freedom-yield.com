#!/usr/bin/env bash
# fixture installer: its heredoc holds the same number of schedule lines as the rendered file (8)
cat > /etc/cron.d/lines <<CRON
17 3 * * * cronuser bash ${REPO}/scripts/run-daily.sh
5 4 * * * cronuser cd ${REPO} && docker exec box refresh
6 4 * * * cronuser bash -c "scripts/run-daily.sh"
@daily cronuser ${REPO}/scripts/helper.sh
7 4 * * * cronuser echo "unterminated
8 4 * * * cronuser ${REPO}/scripts/missing.sh
9 4 * * * cronuser A=1 ${REPO}/scripts/helper.sh | logger -t x
10 4 * * * cronuser
CRON
