FROM git.zontreck.com/packages/arch:build as builder

WORKDIR /app/Switchboard
COPY . .

RUN git clean -xfd && git reset --hard && mkdir outputs
# This allows any branch to be built

WORKDIR /app/Switchboard/bot
RUN dotnet build -c Release
WORKDIR /app/Switchboard/bot/Main/bin/Release/net10.0
RUN tar -cvf /app/Switchboard/outputs/proxybot-x86_64-linux.tgz .


FROM git.zontreck.com/packages/arch:build

WORKDIR /app/bin
COPY --from=builder /app/Switchboard/outputs/proxybot-x86_64-linux.tgz /tmp/
RUN tar -xvf /tmp/proxybot-x86_64-linux.tgz && rm /tmp/*.tgz

WORKDIR /app/data

VOLUME ["/app/data"]

# The port of the bot's web server, which linked connections need. Put a reverse proxy with https in front of it.
ENV HTTP_PORT=8080
EXPOSE 8080

# Set these when starting the container (docker run --env-file, or a secret store). They are not declared here, so that they never end up in an image.
#   BOT_TOKEN              Required. The token of the Discord bot.
#   SWITCHBOARD_TOKEN      Required for linking and proxying. A personal access token with admin access.
#   SWITCHBOARD_TOKENS     Optional. Tokens for other servers: {"https://api.example.com": "atp_..."}
#   DISCORD_CLIENT_SECRET  Optional, for linked connections. The OAuth2 client secret of the Discord application.
#   PUBLIC_URL             Optional, for linked connections. Not a secret: where browsers reach the web server, such as https://bot.example.com
# See bot/README.md.

ADD ./entrypoint.sh /bin/entrypoint
RUN chmod +x /bin/entrypoint
ENTRYPOINT ["/bin/entrypoint"]