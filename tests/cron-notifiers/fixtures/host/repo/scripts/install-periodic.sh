#!/usr/bin/env bash
# a script placed under /etc/cron.daily (no schedule line)
cat > /etc/cron.daily/fx-daily <<'DAILY'
#!/bin/sh
echo daily
DAILY
