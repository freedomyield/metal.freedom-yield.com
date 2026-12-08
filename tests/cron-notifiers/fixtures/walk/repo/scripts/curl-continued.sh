#!/usr/bin/env bash
resp=$(curl -sS --max-time 5 \
	"${url}" 2>/dev/null || echo '{}')
echo "${resp}"
