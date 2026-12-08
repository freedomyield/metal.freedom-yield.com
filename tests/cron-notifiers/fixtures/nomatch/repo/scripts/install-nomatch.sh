#!/usr/bin/env bash
# fixture installer: 8 schedule lines (the rendered file has 8 cron lines and 3 lines of other shapes)
cat > /etc/cron.d/nomatch <<CRON
18 9 * * * cronuser echo hello
19 9 * * * cronuser bash
20 9 * * * cronuser =x
21 9 * * * cronuser bash ${REPO}/scripts/var-twopart.sh
22 9 * * * cronuser bash ${REPO}/scripts/no-token.sh
23 9 * * * cronuser bash ${REPO}/scripts/empty-target.sh
24 9 * * * cronuser bash ${REPO}/scripts/assigned-nothing.sh
25 9 * * * cronuser bash ${REPO}/scripts/tok-var.sh
CRON
