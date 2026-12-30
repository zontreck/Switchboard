import 'dart:io';

import 'package:libac_dart/argparse/Builder.dart';
import 'package:libac_dart/argparse/CLIHelper.dart';
import 'package:libac_dart/argparse/Parser.dart';
import 'package:libac_dart/argparse/types/Bool.dart';
import 'package:libac_dart/argparse/types/String.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/audit.dart';
import 'package:switchboardd/dart/sbproj.dart';
import 'package:switchboardd/migrations.dart';
import 'package:switchboardd/server/atlantis.dart';
import 'package:switchboardd/server/context.dart';
import 'package:switchboardd/server/data.dart';
import 'package:switchboardd/server/image_migration.dart';
import 'package:switchboardd/server/maintenance.dart';
import 'package:switchboardd/server/push.dart';
import 'package:switchboardd/server/router.dart';

Future<void> main(List<String> arguments) async {
  final args = ArgumentParser.parse(arguments);

  final defaults = ArgumentsBuilder.builder()
      .withArgument(StringArgument(name: "dbhost", rawValue: "127.0.0.1"))
      .withArgument(StringArgument(name: "dbuser", rawValue: "user"))
      .withArgument(StringArgument(name: "dbpass", rawValue: "password"))
      .withArgument(StringArgument(name: "dbname", rawValue: "switchboard"))
      .withArgument(BoolArgument(name: "migrate-images", rawValue: "false"))
      .withArgument(BoolArgument(name: "apply", rawValue: "false"))
      .withArgument(BoolArgument(name: "delete-old-images", rawValue: "false"))
      .withArgument(BoolArgument(name: "list-deleted", rawValue: "false"))
      .withArgument(BoolArgument(name: "help", rawValue: "false"))
      .build();

  // Better from the environment: every process can see arguments.
  final env = Platform.environment;
  String? setting(String name, String variable) =>
      args.getArg(name)?.getValue() ?? env[variable];
  final dbhost = setting("dbhost", "SB_MSQL_HOST");
  final dbuser = setting("dbuser", "SB_MSQL_USER");
  final dbpass = setting("dbpass", "SB_MSQL_PASS");
  final dbname = setting("dbname", "SB_MSQL_NAME");

  if (args.hasArg("help") ||
      dbhost == null ||
      dbuser == null ||
      dbpass == null ||
      dbname == null) {
    final hlp = ArgumentHelpers.generateHelpMessage(
      defaults.getArgumentsList(),
      "switchboardd",
    );
    print(hlp);
    exit(0);
  }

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

  print(
    "Switchboard Backend Server ${SBProject.PUBSPEC_VERSION}, "
    "API ${SBProject.BACKEND_VERSION}",
  );
  final atlantisUrl = _address(
    env['ATLANTIS_URL'],
    "https://atlantis.zontreck.com",
  );
  final cdnUrl = _address(env['CDN_URL'], "https://cdn.systemswitchboard.com");
  final migrateImages = args.hasArg("migrate-images");
  final deleteOldImages = args.hasArg("delete-old-images");

  // Not an argument, as everybody on the machine can see those.
  final atlantisToken = env['ATLANTIS_TOKEN'] ?? "";
  if (atlantisToken.isEmpty && !migrateImages && !deleteOldImages) {
    print(
      "[ERR] ATLANTIS_TOKEN is not set. Make an access token in Atlantis with "
      "\"Check who is signed in\", for the product switchboard. See README.md.",
    );
    exit(1);
  }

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

  if (migrateImages || deleteOldImages) {
    final ok = await _images(
      conn,
      atlantisUrl,
      cdnUrl,
      apply: args.hasArg("apply"),
      delete: deleteOldImages,
    );
    await conn.close();
    exit(ok ? 0 : 1);
  }

  final product = _orElse(env['ATLANTIS_PRODUCT'], "switchboard");
  final push = PushConfig.fromEnvironment(env);
  late final Atlantis atlantis;
  atlantis = Atlantis.http(
    url: Uri.parse(atlantisUrl),
    serverToken: atlantisToken,
    product: product,
    onSeen: (who) => syncAccount(
      conn,
      who,
      // So that nobody gets what belonged to a deleted account of that name.
      beforeMove: () => eraseDeletedAccounts(conn, atlantis),
    ),
  );
  final state = ServerState(
    pool: conn,
    atlantis: atlantis,
    cdnUrl: cdnUrl,
    push: push,
  );
  if (args.hasArg("list-deleted")) {
    await _listDeleted(conn, state.atlantis);
    await conn.close();
    exit(0);
  }

  print("[OK]  Accounts are at $atlantisUrl, images at $cdnUrl");

  print("> Scheduling maintenance jobs...");
  scheduleCronJobs(conn);
  scheduleErasing(conn, state.atlantis);
  print("[OK]  Maintenance jobs scheduled");

  // The testing server has the same product in Atlantis, which only knows one
  // server for each.
  final keepsData = switch (_orElse(env['ATLANTIS_DATA'], "").toLowerCase()) {
    "true" => true,
    "false" => false,
    _ => SBProject.BRANCH != "develop",
  };
  if (keepsData) DataKeeper(conn, state.atlantis).start();
  print(
    keepsData
        ? "[OK]  People see in Atlantis how much data they have here, and can have it deleted"
        : "[WARN] This server doesn't tell Atlantis what it has, and doesn't delete what people ask for there. See ATLANTIS_DATA in README.md",
  );

  if (push.enabled) {
    PushService(
      pool: conn,
      feeds: noticeFeeds(Uri.parse(atlantisUrl), product),
      product: product,
      senders: push.senders(),
    ).start();
  }
  print(
    "[OK]  Notifications: iPhone ${push.apple == null ? "off" : "on"}, "
    "Android ${push.google == null ? "off" : "on"}",
  );

  print("> This server will run indefinitely until terminated manually <");
  print(
    "/!\\ To terminate, use CTRL+C, or, if using docker, kill the container. /!\\\n\n",
  );

  final server = await HttpServer.bind(InternetAddress.anyIPv4, 80);

  print("> Now listening on port 80");

  // Requests are handled concurrently; handleRequest never throws.
  server.listen((request) => handleRequest(request, state, auditLogger));
}

String _orElse(String? given, String usual) =>
    given == null || given.isEmpty ? usual : given;

String _address(String? given, String usual) =>
    _orElse(given, usual).replaceFirst(RegExp(r'/+$'), "");

String _ask(String question, {bool secret = false}) {
  stdout.write(question);
  if (secret && stdin.hasTerminal) stdin.echoMode = false;
  try {
    return stdin.readLineSync() ?? "";
  } finally {
    if (secret && stdin.hasTerminal) {
      stdin.echoMode = true;
      print("");
    }
  }
}

/// Shows who would be erased, because they deleted their account in Atlantis.
Future<void> _listDeleted(MySQLConnectionPool pool, Atlantis atlantis) async {
  int found = 0;
  await atlantis.forEachDeleted((id) async {
    final res = await pool.execute(
      "SELECT `UserName`, (SELECT COUNT(*) FROM `Alters` WHERE `User` = :id) AS `n` "
      "FROM `users` WHERE `ID` = :id;",
      {"id": id.toString()},
    );
    for (final row in res.rows) {
      found++;
      print("$id  ${row.colByName('UserName')}  ${row.colByName('n')} alters");
    }
  });
  print("$found accounts here were deleted in Atlantis. Nothing was erased.");
}

/// Moves images from the database to the CDN, or afterwards deletes them here.
Future<bool> _images(
  MySQLConnectionPool pool,
  String atlantisUrl,
  String cdnUrl, {
  required bool apply,
  required bool delete,
}) async {
  print("\nSign in to Atlantis as a developer or admin.");
  final store = CdnImageStore(atlantis: Uri.parse(atlantisUrl), cdnUrl: cdnUrl);
  final username = _ask("Username: ");
  final password = _ask("Password: ", secret: true);
  try {
    try {
      await store.signIn(username, password);
    } on SecondFactorRequired {
      await store.signIn(username, password, code: _ask("Code: "));
    }
  } catch (e) {
    print("[ERR] $e");
    return false;
  }
  try {
    try {
      await store.checkAccess();
    } catch (e) {
      print("[ERR] Nothing was changed. $e");
      return false;
    }
    if (delete) {
      print("Checking that every image is on $cdnUrl...");
      print("This can't be undone. Have a backup of the database.");
      if (_ask('Type "delete" to go on: ') != "delete") return false;
      final missing = await deleteOldImages(pool, store, cdnUrl);
      missing.forEach(print);
      print(missing.isEmpty ? "[OK]  Deleted" : "[ERR] Nothing was deleted");
      return missing.isEmpty;
    }
    print("[OK]  The CDN takes uploads");
    final ImageMigrationReport r;
    try {
      r = await ImageMigration(
        pool: pool,
        store: store,
        cdnUrl: cdnUrl,
        apply: apply,
      ).run();
    } on StateError catch (e) {
      print(
        "[ERR] ${e.message} No alter was changed. Run this again once it works.",
      );
      return false;
    }
    print("""

Images found:          ${r.found}
${apply ? "Copied:               " : "To copy:              "} ${r.copied}
On the CDN already:    ${r.alreadyThere}
Converted to PNG:      ${r.converted}
Moved from old IDs:    ${r.moved}
Deleted at old IDs:    ${r.removed}
Alters updated:        ${r.altersChanged}
Folders updated:       ${r.foldersChanged}
Problems:              ${r.problems.length}""");
    if (!apply) print("\nNothing was changed. Add --apply to do it.");
    return r.complete;
  } finally {
    await store.signOut();
  }
}
