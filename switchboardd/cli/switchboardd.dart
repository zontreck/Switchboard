import 'dart:io';
import 'dart:typed_data';

import 'package:libac_dart/argparse/Builder.dart';
import 'package:libac_dart/argparse/CLIHelper.dart';
import 'package:libac_dart/argparse/Parser.dart';
import 'package:libac_dart/argparse/types/Bool.dart';
import 'package:libac_dart/argparse/types/String.dart';
import 'package:libac_dart/encryption/jwt.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/audit.dart';
import 'package:switchboardd/dart/sbproj.dart';
import 'package:switchboardd/migrations.dart';
import 'package:switchboardd/server/context.dart';
import 'package:switchboardd/server/maintenance.dart';
import 'package:switchboardd/server/router.dart';

Future<void> main(List<String> arguments) async {
  final args = ArgumentParser.parse(arguments);

  final defaults = ArgumentsBuilder.builder()
      .withArgument(StringArgument(name: "dbhost", rawValue: "127.0.0.1"))
      .withArgument(StringArgument(name: "dbuser", rawValue: "user"))
      .withArgument(StringArgument(name: "dbpass", rawValue: "password"))
      .withArgument(StringArgument(name: "dbname", rawValue: "switchboard"))
      .withArgument(BoolArgument(name: "help", rawValue: "false"))
      .build();

  if (args.hasArg("help") || args.count < 4) {
    final hlp = ArgumentHelpers.generateHelpMessage(
      defaults.getArgumentsList(),
      "switchboardd",
    );
    print(hlp);
    exit(0);
  }

  String dbhost = args.getArg("dbhost")?.getValue() ?? "127.0.0.1";
  String dbuser = args.getArg("dbuser")?.getValue() ?? "user";
  String dbpass = args.getArg("dbpass")?.getValue() ?? "changeMe123";
  String dbname = args.getArg("dbname")?.getValue() ?? "switchboard";

  print(
    "  ██████  █     █░ ██▓▄▄▄█████▓ ▄████▄   ██░ ██  ▄▄▄▄    ▒█████   ▄▄▄       ██▀███  ▓█████▄ ",
  );
  print(
    "▒██    ▒ ▓█░ █ ░█░▓██▒▓  ██▒ ▓▒▒██▀ ▀█  ▓██░ ██▒▓█████▄ ▒██▒  ██▒▒████▄    ▓██ ▒ ██▒▒██▀ ██▌",
  );
  print(
    "░ ▓██▄   ▒█░ █ ░█ ▒██▒▒ ▓██░ ▒░▒▓█    ▄ ▒██▀▀██░▒██▒ ▄██▒██░  ██▒▒██  ▀█▄  ▓██ ░▄█ ▒░██   █▌",
  );
  print(
    "  ▒   ██▒░█░ █ ░█ ░██░░ ▓██▓ ░ ▒▓▓▄ ▄██▒░▓█ ░██ ▒██░█▀  ▒██   ██░░██▄▄▄▄██ ▒██▀▀█▄  ░▓█▄   ▌",
  );
  print(
    "▒██████▒▒░░██▒██▓ ░██░  ▒██▒ ░ ▒ ▓███▀ ░░▓█▒░██▓░▓█  ▀█▓░ ████▓▒░ ▓█   ▓██▒░██▓ ▒██▒░▒████▓ ",
  );
  print(
    "▒ ▒▓▒ ▒ ░░ ▓░▒ ▒  ░▓    ▒ ░░   ░ ░▒ ▒  ░ ▒ ░░▒░▒░▒▓███▀▒░ ▒░▒░▒░  ▒▒   ▓▒█░░ ▒▓ ░▒▓░ ▒▒▓  ▒ ",
  );
  print(
    "░ ░▒  ░ ░  ▒ ░ ░   ▒ ░    ░      ░  ▒    ▒ ░▒░ ░▒░▒   ░   ░ ▒ ▒░   ▒   ▒▒ ░  ░▒ ░ ▒░ ░ ▒  ▒ ",
  );
  print(
    "░  ░  ░    ░   ░   ▒ ░  ░      ░         ░  ░░ ░ ░    ░ ░ ░ ░ ▒    ░   ▒     ░░   ░  ░ ░  ░ ",
  );
  print(
    "      ░      ░     ░           ░ ░       ░  ░  ░ ░          ░ ░        ░  ░   ░        ░    ",
  );
  print(
    "                               ░                      ░                              ░      ",
  );

  print("\n\n");

  print("Switchboard Backend Server vAPI::${SBProject.BACKEND_VERSION}");
  print("> Processing safety checks...");
  Directory keyDir = Directory("keys");
  if (await keyDir.exists()) {
    print("[OK]  Keys Directory Exists");
  } else {
    print("[OK]  Creating Keys Directory...");
    await keyDir.create();
  }

  File privKey = File("keys/private.pem");
  String publicKey = "";
  String privateKey = "";
  if (await privKey.exists()) {
    print("[OK]  Located keypair");
  } else {
    print("[OK]  Keypair not found, generating new pair");
    final keys = EncryptionKeys.NewRSAKeys();
    print("[OK]  Keys Generated... Saving...");
    await EncryptionKeys.saveKeyPair(
      keys,
      "keys/public.pem",
      "keys/private.pem",
    );
    print("[OK]  Keys Saved");
  }
  publicKey = await File("keys/public.pem").readAsString();
  privateKey = await File("keys/private.pem").readAsString();
  print("[OK]  Loaded Key Pair from Disk");

  print("> Attempting to establish connection to database...");
  final conn = MySQLConnectionPool(
    host: dbhost,
    port: 3306,
    userName: dbuser,
    password: dbpass,
    databaseName: dbname,
    maxConnections: 999,
    verifyServerCertificate: false,
  );
  print("[OK]  Database connection established");

  print("> Executing database migrator if needed...");
  await Migrator.performMigrations(conn);
  print("[OK]  Migrator loaded");

  print("> Initializing Auditor...");
  Auditor auditLogger = Auditor(pool: conn);
  print("[OK]  Auditor has been initialized");

  Uint8List? placeholderAvatar;
  final placeholderFile = File("placeholder_avatar.png");
  if (await placeholderFile.exists()) {
    placeholderAvatar = await placeholderFile.readAsBytes();
    print("[OK]  Loaded placeholder avatar");
  } else {
    print("[WARN] placeholder_avatar.png not found; missing avatars will 404");
  }

  final state = ServerState(
    pool: conn,
    publicKey: publicKey,
    privateKey: privateKey,
    placeholderAvatar: placeholderAvatar,
  );

  print("> Scheduling maintenance jobs...");
  scheduleCronJobs(conn);
  print("[OK]  Maintenance jobs scheduled");

  print("> This server will run indefinitely until terminated manually <");
  print(
    "/!\\ To terminate, use CTRL+C, or, if using docker, kill the container. /!\\\n\n",
  );

  final server = await HttpServer.bind(InternetAddress.anyIPv4, 80);

  print("> Now listening on port 80");

  // Requests are handled concurrently; handleRequest never throws.
  server.listen((request) => handleRequest(request, state, auditLogger));
}
