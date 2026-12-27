import 'dart:async';

import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:mysql_dart/mysql_dart.dart';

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

/// Runs all periodic jobs once (port of the legacy `executeCronJobs`).
Future<Map<String, int>> executeCronJobs(MySQLConnectionPool pool) async {
  return {
    "audit": await pruneAudit(pool),
    "messages": await pruneDiscord(pool),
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
        "[CRON] Pruned ${result['audit']} audit entries, ${result['messages']} proxied messages",
      );
    } catch (e) {
      print("[CRON] Maintenance failed: $e");
    }
  }

  run();
  return Timer.periodic(interval, (_) => run());
}
