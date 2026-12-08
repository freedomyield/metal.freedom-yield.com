#!/usr/bin/env bash
# fixture installer: its heredoc holds the same number of schedule lines as the rendered file (7)
cat > /etc/cron.d/gaps <<CRON
1 4 * * * cronuser ${REPO}/scripts/dup.sh
2 4 * * * cronuser python3 ${REPO}/scripts/x.py
3 4 * * * cronuser FYD_TARGET=${REPO}/scripts/absent.sh ${REPO}/scripts/helper.sh
4 4 * * * cronuser logger -t x
5 4 * * * cronuser ${REPO}/scripts/helper.sh | logger -t x ; cd /tmp
6 4 * * * cronuser cd /tmp && { } && ${REPO}/scripts/helper.sh
7 4 * * * cronuser ${REPO}/scripts/helper.sh | logger -t x && { }
CRON
