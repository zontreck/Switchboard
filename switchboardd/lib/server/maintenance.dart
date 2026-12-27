import 'dart:async';

import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:mysql_dart/mysql_dart.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/server/atlantis.dart';

/// How long audit entries are retained, in seconds.
const int AUDIT_RETENTION_SECONDS = 60 * 60 * 24;

/// Deletes audit entries older than [AUDIT_RETENTION_SECONDS].
Future<int> pruneAudit(MySQLConnectionPool pool) async {
  final res = await pool.execute(
    "DELETE FROM `Audit` WHERE `Timestamp` < :cutoff;",
    {"cutoff": TimeUtils.getUnixTimestamp() - AUDIT_RETENTION_SECONDS},
  );
  return res.affectedRows.toInt();
}

/// How long the bot can say who sent a proxied message, in seconds.
const int MESSAGE_RETENTION_SECONDS = 60 * 60 * 24 * 90;

Future<int> pruneDiscord(MySQLConnectionPool pool) async {
  final now = TimeUtils.getUnixTimestamp();
  await pool.execute("DELETE FROM `DiscordPending` WHERE `Expires` < :now;", {
    "now": now,
  });
  final res = await pool.execute(
    "DELETE FROM `DiscordMessages` WHERE `SentAt` < :cutoff;",
    {"cutoff": now - MESSAGE_RETENTION_SECONDS},
  );
  return res.affectedRows.toInt();
}

/// How long a phone counts that the app wasn't opened on, in seconds.
const int DEVICE_RETENTION_SECONDS = 60 * 60 * 24 * 180;

Future<int> pruneDevices(MySQLConnectionPool pool) async {
  final res = await pool.execute(
    "DELETE FROM `PushDevices` WHERE `SeenAt` < :cutoff;",
    {"cutoff": TimeUtils.getUnixTimestamp() - DEVICE_RETENTION_SECONDS},
  );
  return res.affectedRows.toInt();
}

/// Erases what is here about accounts that were deleted in Atlantis. Answers how
/// many that were.
Future<int> eraseDeletedAccounts(
  MySQLConnectionPool pool,
  Atlantis atlantis,
) async {
  int erased = 0;
  await atlantis.forEachDeleted((id) async {
    if (await eraseAccount(pool, id)) erased++;
  });
  return erased;
}

/// Runs [eraseDeletedAccounts] now and then every [interval].
Timer scheduleErasing(
  MySQLConnectionPool pool,
  Atlantis atlantis, {
  Duration interval = const Duration(minutes: 10),
}) {
  bool busy = false;
  Future<void> run() async {
    if (busy) return;
    busy = true;
    try {
      final erased = await eraseDeletedAccounts(pool, atlantis);
      if (erased > 0) print("[CRON] Erased $erased deleted accounts");
    } catch (e) {
      print("[CRON] Couldn't erase deleted accounts, trying again later: $e");
    } finally {
      busy = false;
    }
  }

  run();
  return Timer.periodic(interval, (_) => run());
}

/// Runs all periodic jobs once (port of the legacy `executeCronJobs`).
Future<Map<String, int>> executeCronJobs(MySQLConnectionPool pool) async {
  return {
    "audit": await pruneAudit(pool),
    "messages": await pruneDiscord(pool),
    "devices": await pruneDevices(pool),
  };
}

/// Runs [executeCronJobs] now and then every [interval].
Timer scheduleCronJobs(
  MySQLConnectionPool pool, {
  Duration interval = const Duration(hours: 1),
}) {
  Future<void> run() async {
    try {
      final result = await executeCronJobs(pool);
      print(
        "[CRON] Pruned ${result['audit']} audit entries, ${result['messages']} proxied messages, ${result['devices']} phones",
      );
    } catch (e) {
      print("[CRON] Maintenance failed: $e");
    }
  }

  run();
  return Timer.periodic(interval, (_) => run());
}
