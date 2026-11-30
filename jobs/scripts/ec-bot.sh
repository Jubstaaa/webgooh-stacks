#!/bin/bash
echo "trap: kill $$"
exec docker run --rm --init --env-file /opt/ec-bot/.env ghcr.io/jubstaaa/ec-bot:9ddb18a8dec18678a6a7a410348983a96506f127
