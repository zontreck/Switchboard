# The Discord bot. Only what it needs to run ends up in the image.
FROM mcr.microsoft.com/dotnet/sdk:10.0-alpine AS builder

# The build number is the number of commits.
RUN command -v git >/dev/null || apk add --no-cache git

WORKDIR /src

# The packages first, so that they are only downloaded again when they change.
COPY bot/LibSB/LibSwitchboard.csproj bot/LibSB/
COPY bot/Main/switchboard.csproj bot/Main/
RUN dotnet restore bot/Main/switchboard.csproj

COPY . .
RUN dotnet publish bot/Main/switchboard.csproj -c Release --no-restore -p:UseAppHost=false -o /out


FROM mcr.microsoft.com/dotnet/runtime:10.0-alpine

COPY --from=builder /out /app/bin

WORKDIR /app/data

VOLUME ["/app/data"]

# The port of the bot's web server, which linked connections need. Put a reverse proxy with https in front of it.
ENV HTTP_PORT=8080
EXPOSE 8080

# The tag of this image, from which the bot updates itself: "latest" for master, "dev" for develop.
ARG IMAGE_TAG=latest
ENV IMAGE_TAG=$IMAGE_TAG

# Set these when starting the container (docker run --env-file, or a secret store). They are not declared here, so that they never end up in an image.
#   BOT_TOKEN              Required. The token of the Discord bot.
#   SWITCHBOARD_TOKEN      Required for linking and proxying. A personal access token with admin access.
#   SWITCHBOARD_TOKENS     Optional. Tokens for other servers: {"https://api.example.com": "atp_..."}
#   DISCORD_CLIENT_SECRET  Optional, for linked connections. The OAuth2 client secret of the Discord application.
#   PUBLIC_URL             Optional, for linked connections. Not a secret: where browsers reach the web server, such as https://bot.example.com
#   AUTO_UPDATE            Optional. "false" keeps the version of this image. Otherwise the bot downloads newer ones to /app/data/updates.
# See bot/README.md.

# The bot reads its settings from the environment by itself. Secrets are not passed as arguments, because every process can see those.
ENTRYPOINT ["dotnet", "/app/bin/switchboard.dll", "--docker"]
