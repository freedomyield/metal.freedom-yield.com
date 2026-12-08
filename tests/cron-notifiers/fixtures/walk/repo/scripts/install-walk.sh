#!/usr/bin/env bash
# fixture installer: 7 schedule lines in the heredoc, 7 in the rendered file
cat > /etc/cron.d/walk <<CRON
11 5 * * * cronuser bash ${REPO}/scripts/drv-var.sh
12 5 * * * cronuser bash ${REPO}/scripts/curl-continued.sh
13 5 * * * cronuser bash ${REPO}/scripts/commented.sh
14 5 * * * cronuser bash ${REPO}/scripts/chain-top.sh
15 5 * * * cronuser bash ${REPO}/scripts/inline-mark.sh
16 5 * * * cronuser bash ${REPO}/scripts/resolved-var.sh
17 5 * * * cronuser bash ${REPO}/scripts/direct-top.sh
CRON
