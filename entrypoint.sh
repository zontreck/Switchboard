#!/bin/bash
# 
# This is the entrypoint for the Switchboard Discord bot docker image.
# The bot reads its settings from the environment by itself. Secrets are not passed as arguments, because every process can see those.

exec /app/bin/switchboard --docker "$@"
