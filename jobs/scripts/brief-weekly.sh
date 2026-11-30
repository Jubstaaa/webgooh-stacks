#!/bin/sh
set -e
curl -sf -X POST \
  -H "Authorization: Bearer $BRIEF_GH_TOKEN" \
  -H "Accept: application/vnd.github+json" \
  https://api.github.com/repos/Jubstaaa/brief/actions/workflows/weekly.yml/dispatches \
  -d "{\"ref\":\"main\"}"
echo "weekly workflow dispatched"
