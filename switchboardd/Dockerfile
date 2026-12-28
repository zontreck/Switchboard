# The API server: one program, and the few system files it needs.
FROM dart:3.14 AS builder

WORKDIR /app

# The packages first, so that they are only downloaded again when they change.
COPY pubspec.yaml ./
RUN dart pub get

COPY . .
RUN dart pub get --offline && dart compile exe -o /switchboardd cli/switchboardd.dart


# Nothing else is in it, not even a shell.
FROM scratch

COPY --from=builder /runtime/ /
COPY --from=builder /switchboardd /bin/switchboardd

EXPOSE 80

# It reads its settings from the environment. See README.md.
ENTRYPOINT ["/bin/switchboardd"]
