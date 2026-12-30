import 'dart:convert';

import 'package:switchboardd/db.dart';
import 'package:libac_dart/omv/types/constants.dart';
import 'package:libac_dart/utils/TimeUtils.dart';
import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:mysql_dart/mysql_dart.dart';

/// This file contains all instructions related to the migration system.
///
/// 1. Migrator class
/// 2. Migration subclasses
///
/// Criteria:
/// Migrations must be simple and easy to implement. They should not require
/// excessive effort to implement.

/// Base class for all database migrations.
abstract class Migration {
  /// A unique identifier for this migration.
  ///
  /// This should generally be a timestamp or another sortable identifier.
  String get migrationID;

  /// Executes the migration.
  Future<void> execute(MySQLConnection connection);
}

/// A very basic signal that can be thrown in the event a migration has already been executed and should be skipped.
class MigrationExecutedException implements Exception {}

/// Creates the table used to track executed migrations.
class MIGCreateMigrationsTable implements Migration {
  @override
  String get migrationID => '0001_MakeMigrationsTable';

  @override
  Future<void> execute(MySQLConnection connection) async {
    try {
      await connection.execute('''
      CREATE TABLE migrations (
        migration VARCHAR(255) NOT NULL UNIQUE PRIMARY KEY
      )
    ''');
    } catch (E) {
      throw MigrationExecutedException();
    }
  }
}

/// Initializes the database using the basic tables
///
/// NOTE: Migration history was squashed after the alpha build was stabilized.
class MIGInitializeDB implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    try {
      await connection.execute('''
      CREATE TABLE `users` (
        `UserName` varchar(64) DEFAULT NULL, 
        `PasswordSalt` varchar(255) DEFAULT NULL, 
        `PasswordHash` varchar(255) DEFAULT NULL, 
        `DisplayName` varchar(255) DEFAULT NULL, 
        `ID` varchar(64) NOT NULL, 
        `AccountLevel` int(11) NOT NULL DEFAULT 1, 
        PRIMARY KEY (`ID`), 
        UNIQUE KEY `UserName` (`UserName`)) 
        ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
    ''');

      await connection.execute('''
      CREATE TABLE `Access` (  
        `User` varchar(64) DEFAULT NULL,  
        `Token` varchar(64) NOT NULL,  
        `TokenScope` int(11) NOT NULL DEFAULT 0,  
        `TokenFlags` int(11) NOT NULL DEFAULT 0,  
        `Expire` int(11) NOT NULL DEFAULT 0,  
        `IssuedAt` int(11) NOT NULL DEFAULT 0,  
        PRIMARY KEY (`Token`),  
        UNIQUE KEY `User` (`User`,`Token`),  
        CONSTRAINT `Access_ibfk_1` FOREIGN KEY (`User`) REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE) 
        ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
    ''');

      await connection.execute('''
      CREATE TABLE `Alters` (  
        `User` varchar(64) NOT NULL,  
        `ID` varchar(64) NOT NULL,  
        `Name` varchar(255) DEFAULT NULL,  
        `Avatar` varchar(64) DEFAULT NULL,  
        `Fields` blob DEFAULT NULL,  
        `SubID` int(11) DEFAULT NULL,  
        `ParentID` varchar(64) DEFAULT NULL,  
        `Flags` int(11) NOT NULL DEFAULT 0,  
        PRIMARY KEY (`ID`),  
        UNIQUE KEY `ID` (`ID`),  
        KEY `User` (`User`),  
        CONSTRAINT `Alters_ibfk_1` FOREIGN KEY (`User`) REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
    ''');

      await connection.execute('''
      CREATE TABLE `Audit` ( 
        `ID` varchar(64) NOT NULL,  
        `RequestType` varchar(12) DEFAULT NULL,  
        `RequestPath` varchar(255) DEFAULT NULL,  
        `RequestData` text DEFAULT NULL,  
        `RequestHeaders` text CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL, 
        `Timestamp` int(11) NOT NULL,  
        PRIMARY KEY (`ID`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
    ''');

      await connection.execute('''
      CREATE TABLE `Avatars` (  
        `User` varchar(64) NOT NULL,  
        `AlterId` varchar(64) NOT NULL,  
        `ImageType` varchar(255) NOT NULL DEFAULT 'image/webp',  
        `ImageBinary` longblob NOT NULL,  
        `Timestamp` int(11) NOT NULL,  
        PRIMARY KEY (`AlterId`),  
        UNIQUE KEY `AlterId` (`AlterId`),  
        KEY `User` (`User`),  
        CONSTRAINT `Avatars_ibfk_1` FOREIGN KEY (`User`) REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE,  
        CONSTRAINT `Avatars_ibfk_2` FOREIGN KEY (`AlterId`) REFERENCES `Alters` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
    ''');

      await connection.execute('''
      CREATE TABLE `Feedback` (  
        `User` varchar(64) NOT NULL,  
        `ID` varchar(64) NOT NULL,  
        `Name` varchar(255) NOT NULL,  
        `Type` int(11) NOT NULL,  
        `Status` int(11) NOT NULL DEFAULT 0, 
        `RootMessage` varchar(64) DEFAULT NULL, 
        `LastMessage` varchar(64) DEFAULT NULL,  
        `Created` int(11) NOT NULL,  
        `Updated` int(11) NOT NULL,  
        PRIMARY KEY (`ID`),  
        UNIQUE KEY `ID` (`ID`),  
        KEY `User` (`User`),  
        CONSTRAINT `Feedback_ibfk_1` FOREIGN KEY (`User`) REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
    ''');

      await connection.execute('''
      CREATE TABLE `FeedbackMessages` (  
        `ID` varchar(64) NOT NULL,  
        `Feedback` varchar(64) NOT NULL,  
        `User` varchar(64) NOT NULL,  
        `Message` text NOT NULL,  
        `Created` int(11) NOT NULL,  
        PRIMARY KEY (`ID`),  
        UNIQUE KEY `ID` (`ID`),  
        KEY `User` (`User`),  
        KEY `Feedback` (`Feedback`),  
        CONSTRAINT `FeedbackMessages_ibfk_1` FOREIGN KEY (`User`) REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE,  
        CONSTRAINT `FeedbackMessages_ibfk_2` FOREIGN KEY (`Feedback`) REFERENCES `Feedback` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
    ''');

      await connection.execute('''
      CREATE TABLE `Fields` (  
        `User` varchar(64) NOT NULL,  
        `ID` varchar(64) NOT NULL,  
        `FieldName` varchar(255) NOT NULL,  
        `FieldType` int(11) NOT NULL DEFAULT 1,  
        `SortOrder` int(11) NOT NULL DEFAULT 0,  
        PRIMARY KEY (`ID`),  
        UNIQUE KEY `User` (`User`,`ID`),  
        CONSTRAINT `Fields_ibfk_1` FOREIGN KEY (`User`) REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
    ''');

      await connection.execute('''
      CREATE TABLE `Fronting` ( 
        `ID` varchar(64) NOT NULL,  
        `User` varchar(64) NOT NULL,  
        `AlterID` varchar(64) NOT NULL,  
        `StartTime` int(11) NOT NULL DEFAULT 0,  
        `EndTime` int(11) NOT NULL DEFAULT 0,  
        PRIMARY KEY (`ID`),  
        UNIQUE KEY `ID` (`ID`),  
        KEY `User` (`User`),  
        KEY `AlterID` (`AlterID`),  
        CONSTRAINT `Fronting_ibfk_1` FOREIGN KEY (`User`) REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE, 
        CONSTRAINT `Fronting_ibfk_2` FOREIGN KEY (`AlterID`) REFERENCES `Alters` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
    ''');

      await connection.execute('''
      CREATE TABLE `Images` (  
        `OwnerID` varchar(64) NOT NULL,  
        `ImageID` varchar(64) NOT NULL,  
        `ImageType` varchar(255) NOT NULL DEFAULT 'image/webp', 
        `ImageBinary` longblob NOT NULL,  
        `Timestamp` int(11) NOT NULL,  
        PRIMARY KEY (`ImageID`),  
        UNIQUE KEY `ImageID` (`ImageID`), 
        KEY `OwnerID` (`OwnerID`),  
        CONSTRAINT `Images_ibfk_1` FOREIGN KEY (`OwnerID`) REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
    ''');
    } catch (E) {
      throw MigrationExecutedException();
    }
  }

  @override
  String get migrationID => "0002_InitializeDB";
}

/// Creates the folders support tables and migrates existing users accordingly
class MIGFolders implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    try {
      await connection.execute('''
      CREATE TABLE `Folders` (  
        `ID` varchar(64) NOT NULL,  
        `ParentFolder` varchar(64) DEFAULT NULL,  
        `Name` varchar(255) NOT NULL,  
        `UserID` varchar(64) NOT NULL,  
        `Created` bigint(20) NOT NULL,  
        `Modified` bigint(20) NOT NULL,  
        `Color` varchar(24) NOT NULL DEFAULT '[0,0,0,0]',  
        `Description` text DEFAULT NULL,  
        PRIMARY KEY (`ID`),  
        UNIQUE KEY `UK_Folder_Name` (`ParentFolder`,`Name`),  
        KEY `FK_Folders_User` (`UserID`),  
        CONSTRAINT `FK_Folders_User` FOREIGN KEY (`UserID`) REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE) 
        ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
    ''');

      await connection.execute('''
      CREATE TABLE `FolderEntries` (  
        `ID` varchar(64) NOT NULL,  
        `FolderID` varchar(64) NOT NULL,  
        `Name` varchar(255) NOT NULL,  
        `EntryType` varchar(32) NOT NULL,  
        `TargetID` varchar(64) DEFAULT NULL,  
        `Created` bigint(20) NOT NULL,  
        `UserID` varchar(64) DEFAULT NULL,  
        PRIMARY KEY (`ID`),  
        UNIQUE KEY `UK_Entry_Name` (`FolderID`,`Name`),  
        KEY `FKUserID` (`UserID`),  
        CONSTRAINT `FKUserID` FOREIGN KEY (`UserID`) REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE,  
        CONSTRAINT `FK_FolderEntries_Folder` FOREIGN KEY (`FolderID`) REFERENCES `Folders` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE) 
        ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
    ''');

      final users = await connection.execute("SELECT * FROM `users`;");
      for (ResultSetRow row in users.rows) {
        final rootID = UUID.v4().toString();
        final rootName = "root";
        final rowAssoc = row.assoc();
        final userID = rowAssoc["ID"];
        final parentFolder = NULL_KEY;
        final creationTime = TimeUtils.getUnixTimestamp();
        final color = "[0,0,0,0]";
        final description = "";

        await connection.execute(
          '''
        INSERT INTO `Folders` (`ID`, `ParentFolder`, `Name`, `UserID`, `Created`, `Modified`, `Color`, `Description`) VALUES (:ID, :Parent, :Name, :UID, :Created, :Mod, :Color, :Desc);
      ''',
          {
            "ID": rootID,
            "Parent": parentFolder,
            "Name": rootName,
            "UID": userID,
            "Created": creationTime,
            "Mod": creationTime,
            "Color": color,
            "Desc": description,
          },
        );
      }
    } catch (E) {
      throw MigrationExecutedException();
    }
  }

  @override
  String get migrationID => "0003_Folders";
}

/// Add necessary data fields for proxy info to alters
class MIGProxyInfo implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    try {
      await connection.execute('''
      ALTER TABLE `Alters` ADD ProxyName VARCHAR(64) NOT NULL DEFAULT '' AFTER Flags;
    ''');

      await connection.execute('''
      ALTER TABLE `Alters` ADD Proxies TEXT NULL AFTER ProxyName;
    ''');
    } catch (E) {
      throw MigrationExecutedException();
    }
  }

  @override
  String get migrationID => "0004_AddProxyInfoToAlters";
}

/// Adapt the access table
class MIGAccessTokens implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    await connection.execute('''ALTER TABLE `Access`
    MODIFY COLUMN `Token` VARCHAR(255) NOT NULL,
    DROP COLUMN `TokenScope`,
    DROP COLUMN `TokenFlags`,
    DROP COLUMN `Expire`,
    DROP COLUMN `IssuedAt`;''');
  }

  @override
  String get migrationID => "0005_AccessTokens";
}

/// Remove the access table.
///
/// The new signed JWT Tokens do not require us to store anything, and the issuer can still be validated.
class MIGAccessTokens2 implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    await connection.execute('''DROP TABLE `Access`;''');
  }

  @override
  String get migrationID => "0005_AccessTokens2";
}

class MIGAuthTokens implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `AccessTokens` (
`User` VARCHAR (64),
`ID` VARCHAR (64) UNIQUE,
`Token` BLOB,
`Expires` int,
PRIMARY KEY (`ID`),
CONSTRAINT `FKUser` FOREIGN KEY (`User`) REFERENCES `users`(`ID`) ON DELETE CASCADE ON UPDATE CASCADE
      )
        ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
''');
  }

  @override
  String get migrationID => "0006_MkAuthTokenTable";
}

/// Extends the access token table so tokens can be listed, labelled and revoked.
///
/// - `TokenHash` stores a SHA-256 hash of the signed token, never the token itself.
/// - `Revoked` / `RevokedAt` mark a token as revoked; a revoked token is refused even if its signature and expiry are valid.
/// - Rows written before this migration cannot be matched to a token ID, so they are removed.
class MIGAccessTokenRevocation implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    await connection.execute("DELETE FROM `AccessTokens`;");
    await connection.execute('''
      ALTER TABLE `AccessTokens`
        DROP COLUMN `Token`,
        MODIFY COLUMN `User` VARCHAR(64) NOT NULL,
        MODIFY COLUMN `Expires` BIGINT NOT NULL DEFAULT 0,
        ADD COLUMN `TokenHash` VARCHAR(64) NOT NULL DEFAULT '' AFTER `ID`,
        ADD COLUMN `Scope` INT NOT NULL DEFAULT 0 AFTER `TokenHash`,
        ADD COLUMN `Flags` INT NOT NULL DEFAULT 0 AFTER `Scope`,
        ADD COLUMN `IssuedAt` BIGINT NOT NULL DEFAULT 0 AFTER `Flags`,
        ADD COLUMN `LastUsed` BIGINT NOT NULL DEFAULT 0,
        ADD COLUMN `Label` VARCHAR(255) NOT NULL DEFAULT '',
        ADD COLUMN `Revoked` TINYINT(1) NOT NULL DEFAULT 0,
        ADD COLUMN `RevokedAt` BIGINT NOT NULL DEFAULT 0,
        ADD INDEX `IDX_AccessTokens_Expires` (`Expires`),
        ADD INDEX `IDX_AccessTokens_Revoked` (`Revoked`);
    ''');
  }

  @override
  String get migrationID => "0007_AccessTokenRevocation";
}

/// Accounts and tokens moved to Atlantis.
///
/// The password columns of `users` stay for now: importing accounts into
/// Atlantis needs them. See README.md for when to drop them.
class MIGAtlantis implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    await connection.execute("DROP TABLE IF EXISTS `AccessTokens`;");
    await connection.execute(
      "ALTER TABLE `users` ADD COLUMN IF NOT EXISTS `FrontChanged` BIGINT NOT NULL DEFAULT 0;",
    );
    await connection.execute('''
      ALTER TABLE `Alters`
        MODIFY COLUMN `Avatar` VARCHAR(1024) DEFAULT NULL,
        ADD COLUMN IF NOT EXISTS `Banner` VARCHAR(1024) NOT NULL DEFAULT '' AFTER `Avatar`,
        ADD COLUMN IF NOT EXISTS `SortOrder` INT NOT NULL DEFAULT 0;
    ''');
    // Everybody keeps the order they had.
    await connection.execute('''
      UPDATE `Alters` a JOIN (
        SELECT `ID`, ROW_NUMBER() OVER (PARTITION BY `User` ORDER BY `SubID`, `Name`, `ID`) - 1 AS n
        FROM `Alters`
      ) o ON o.`ID` = a.`ID` SET a.`SortOrder` = o.n;
    ''');
  }

  @override
  String get migrationID => "0008_Atlantis";
}

/// Reads the two ways folder colors were stored, `[A,R,G,B]` and `AARRGGBB`.
/// The invisible default becomes no color.
String folderColor(String stored) {
  var color = stored.trim();
  final list = RegExp(r'^\[\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\]$')
      .firstMatch(color);
  if (list != null) {
    color = list
        .groups([1, 2, 3, 4])
        .map(
          (v) => int.parse(v!).clamp(0, 255).toRadixString(16).padLeft(2, '0'),
        )
        .join();
  }
  if (!RegExp(r'^[0-9A-Fa-f]{8}$').hasMatch(color)) return "";
  if (color.startsWith("00")) return "";
  return color.toUpperCase();
}

/// Folders become a plain tree with alters in it, in an order, and there are
/// tags.
///
/// Before, everybody had a folder called "root" with everything below it, and
/// what was in folders was a list of names, with untyped references. Foreign
/// keys now see to it that nothing is left behind. What was there before is
/// kept in `FoldersBefore0009` and `FolderEntriesBefore0009`.
class MIGOrganize implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    const table =
        "ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci";
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `Tags` (
        `ID` VARCHAR(64) NOT NULL PRIMARY KEY,
        `UserID` VARCHAR(64) NOT NULL,
        `Name` VARCHAR(255) NOT NULL,
        `Color` VARCHAR(24) NOT NULL DEFAULT '',
        `SortOrder` INT NOT NULL DEFAULT 0,
        CONSTRAINT `FK_Tags_User` FOREIGN KEY (`UserID`) REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE
      ) $table;
    ''');
    for (final (name, key, owner) in const [
      ("AlterFolders", "FolderID", "Folders"),
      ("AlterTags", "TagID", "Tags"),
    ]) {
      await connection.execute('''
        CREATE TABLE IF NOT EXISTS `$name` (
          `$key` VARCHAR(64) NOT NULL,
          `AlterID` VARCHAR(64) NOT NULL,
          `SortOrder` INT NOT NULL DEFAULT 0,
          PRIMARY KEY (`$key`, `AlterID`),
          CONSTRAINT `FK_${name}_Owner` FOREIGN KEY (`$key`) REFERENCES `$owner` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE,
          CONSTRAINT `FK_${name}_Alter` FOREIGN KEY (`AlterID`) REFERENCES `Alters` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE
        ) $table;
      ''');
    }
    for (final (name, columns) in const [
      (
        "Folders",
        "`ID`, `ParentFolder`, `Name`, `UserID`, `Created`, `Modified`, `Color`, `Description`",
      ),
      (
        "FolderEntries",
        "`ID`, `FolderID`, `Name`, `EntryType`, `TargetID`, `Created`, `UserID`",
      ),
    ]) {
      await connection.execute(
        "CREATE TABLE IF NOT EXISTS `${name}Before0009` LIKE `$name`;",
      );
      await connection.execute(
        "INSERT IGNORE INTO `${name}Before0009` ($columns) SELECT $columns FROM `$name`;",
      );
    }

    // From here on, only the copies are read, so that this can be repeated.
    // Old databases have a foreign key for the parent already, by whatever
    // name. It needs the index below, and could delete everything in "root"
    // along with it. The one that is added at the end takes its place.
    final keys = await connection.execute('''
      SELECT DISTINCT `CONSTRAINT_NAME` AS n FROM `information_schema`.`KEY_COLUMN_USAGE`
      WHERE `TABLE_SCHEMA` = DATABASE() AND `TABLE_NAME` = 'Folders'
        AND `COLUMN_NAME` = 'ParentFolder' AND `REFERENCED_TABLE_NAME` IS NOT NULL;
    ''');
    for (final row in keys.rows) {
      final name = "${row.colByName('n')}".replaceAll("`", "``");
      await connection.execute(
        "ALTER TABLE `Folders` DROP FOREIGN KEY `$name`;",
      );
    }
    await connection.execute(
      "DROP INDEX IF EXISTS `UK_Folder_Name` ON `Folders`;",
    );
    await connection.execute(
      "ALTER TABLE `Folders` ADD COLUMN IF NOT EXISTS `SortOrder` INT NOT NULL DEFAULT 0;",
    );

    // Whoever's folder was only listed in another, but doesn't say so itself.
    await connection.execute('''
      UPDATE `Folders` f
      JOIN `FolderEntriesBefore0009` e ON (e.`ID` = f.`ID` OR e.`TargetID` = f.`ID`)
        AND e.`UserID` = f.`UserID` AND e.`FolderID` <> f.`ID` AND e.`EntryType` <> 'sb/alter'
      JOIN `Folders` p ON p.`ID` = e.`FolderID`
      SET f.`ParentFolder` = e.`FolderID`
      WHERE f.`ParentFolder` IS NULL OR f.`ParentFolder` NOT IN (SELECT `ID` FROM `FoldersBefore0009`);
    ''');

    await connection.execute('''
      INSERT IGNORE INTO `AlterFolders` (`FolderID`, `AlterID`, `SortOrder`)
      SELECT f.`ID`, a.`ID`, ROW_NUMBER() OVER (PARTITION BY f.`ID` ORDER BY a.`SortOrder`) - 1
      FROM `FolderEntriesBefore0009` e
      JOIN `Folders` f ON f.`ID` = e.`FolderID`
      JOIN `Alters` a ON a.`ID` = COALESCE(e.`TargetID`, e.`ID`) AND a.`User` = f.`UserID`;
    ''');

    // Each account's first "root" at the top goes, and what was in it moves up.
    await connection.execute('''
      DELETE f FROM `Folders` f JOIN (
        SELECT b.`ID`, ROW_NUMBER() OVER (PARTITION BY b.`UserID` ORDER BY b.`Created`, b.`ID`) AS n
        FROM `FoldersBefore0009` b
        WHERE b.`Name` = 'root' AND (
          b.`ParentFolder` IS NULL OR b.`ParentFolder` NOT IN (SELECT `ID` FROM `FoldersBefore0009`)
        )
      ) r ON r.`ID` = f.`ID` AND r.n = 1;
    ''');
    await connection.execute('''
      UPDATE `Folders` f LEFT JOIN `Folders` p ON p.`ID` = f.`ParentFolder` AND p.`UserID` = f.`UserID`
      SET f.`ParentFolder` = NULL WHERE p.`ID` IS NULL OR p.`ID` = f.`ID`;
    ''');
    await connection.execute('''
      UPDATE `Folders` f JOIN (
        SELECT `ID`, ROW_NUMBER() OVER (PARTITION BY `UserID` ORDER BY `Name`, `ID`) - 1 AS n FROM `Folders`
      ) o ON o.`ID` = f.`ID` SET f.`SortOrder` = o.n;
    ''');

    final colors = await connection.execute(
      "SELECT DISTINCT `Color` FROM `Folders`;",
    );
    for (final row in colors.rows) {
      final stored = "${row.colByName('Color')}";
      await connection.execute(
        "UPDATE `Folders` SET `Color` = :color WHERE `Color` = :stored;",
        {"color": folderColor(stored), "stored": stored},
      );
    }
    await connection.execute('''
      ALTER TABLE `Folders`
        ALTER COLUMN `Color` SET DEFAULT '',
        ADD CONSTRAINT `FK_Folders_Parent` FOREIGN KEY IF NOT EXISTS (`ParentFolder`)
          REFERENCES `Folders` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE;
    ''');
    // Emptied rather than dropped, so that repeating this never fails.
    await connection.execute("DELETE FROM `FolderEntries`;");
  }

  @override
  String get migrationID => "0009_Organize";
}

/// What the Discord bot needs: whose Discord account is whose, and which alter
/// a proxied message is from. Never what a message says.
class MIGDiscord implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    const table =
        "ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci";
    const user =
        "FOREIGN KEY (`User`) REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE";
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `DiscordPending` (
        `DiscordID` VARCHAR(20) NOT NULL PRIMARY KEY,
        `DiscordName` VARCHAR(64) NOT NULL,
        `CodeHash` VARCHAR(64) NOT NULL UNIQUE,
        `Expires` BIGINT NOT NULL,
        `User` VARCHAR(64) DEFAULT NULL,
        `ConfirmHash` VARCHAR(64) DEFAULT NULL,
        `Attempts` INT NOT NULL DEFAULT 0,
        CONSTRAINT `FK_DiscordPending_User` $user
      ) $table;
    ''');
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `DiscordLinks` (
        `DiscordID` VARCHAR(20) NOT NULL PRIMARY KEY,
        `User` VARCHAR(64) NOT NULL,
        `DiscordName` VARCHAR(64) NOT NULL,
        `LinkedAt` BIGINT NOT NULL,
        `ProxyMode` VARCHAR(16) NOT NULL DEFAULT 'tags',
        CONSTRAINT `FK_DiscordLinks_User` $user
      ) $table;
    ''');
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `DiscordMessages` (
        `MessageID` VARCHAR(20) NOT NULL PRIMARY KEY,
        `ChannelID` VARCHAR(20) NOT NULL,
        `GuildID` VARCHAR(20) DEFAULT NULL,
        `DiscordID` VARCHAR(20) NOT NULL,
        `AlterID` VARCHAR(64) NOT NULL,
        `SentAt` BIGINT NOT NULL,
        KEY `IDX_DiscordMessages_Sent` (`SentAt`),
        KEY `IDX_DiscordMessages_Discord` (`DiscordID`),
        CONSTRAINT `FK_DiscordMessages_Alter` FOREIGN KEY (`AlterID`) REFERENCES `Alters` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE
      ) $table;
    ''');
  }

  @override
  String get migrationID => "0010_Discord";
}

/// Phones that get notifications, and what is still to be sent to them.
class MIGPush implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    const table =
        "ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci";
    const user =
        "FOREIGN KEY (`User`) REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE";
    const token = "`Token` VARCHAR(512) CHARACTER SET ascii COLLATE ascii_bin";
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `PushDevices` (
        $token NOT NULL PRIMARY KEY,
        `User` VARCHAR(64) NOT NULL,
        `Platform` VARCHAR(16) NOT NULL,
        `Sandbox` TINYINT NOT NULL DEFAULT 0,
        `SeenAt` BIGINT NOT NULL,
        CONSTRAINT `FK_PushDevices_User` $user
      ) $table;
    ''');
    // Whoever isn't in here wants everything.
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `PushSettings` (
        `User` VARCHAR(64) NOT NULL PRIMARY KEY,
        `Switchboard` TINYINT NOT NULL DEFAULT 1,
        `System` TINYINT NOT NULL DEFAULT 1,
        CONSTRAINT `FK_PushSettings_User` $user
      ) $table;
    ''');
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `PushMessages` (
        `ID` BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
        $token NOT NULL,
        `NoticeID` BIGINT NOT NULL,
        `Title` VARCHAR(255) NOT NULL,
        `Body` VARCHAR(512) NOT NULL,
        `Link` VARCHAR(500) DEFAULT NULL,
        `Attempts` INT NOT NULL DEFAULT 0,
        `DueAt` BIGINT NOT NULL,
        `Expires` BIGINT NOT NULL,
        KEY `IDX_PushMessages_Due` (`DueAt`),
        CONSTRAINT `FK_PushMessages_Device` FOREIGN KEY (`Token`) REFERENCES `PushDevices` (`Token`) ON DELETE CASCADE
      ) $table;
    ''');
    // How far each feed of Atlantis was read, and which notices were passed on,
    // as one can be in both.
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `PushFeeds` (
        `Feed` VARCHAR(16) NOT NULL PRIMARY KEY,
        `LastNotice` BIGINT NOT NULL
      ) $table;
    ''');
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `PushNotices` (
        `NoticeID` BIGINT NOT NULL PRIMARY KEY
      ) $table;
    ''');
  }

  @override
  String get migrationID => "0011_Push";
}

/// Which accounts got the ID that they have in Atlantis, so that the images they
/// have on the CDN under the old one can follow. `NewID` is empty if those are
/// only to be deleted.
class MIGMovedAccounts implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `MovedAccounts` (
        `OldID` VARCHAR(64) NOT NULL PRIMARY KEY,
        `NewID` VARCHAR(64) NOT NULL,
        `MovedAt` BIGINT NOT NULL
      ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
    ''');
  }

  @override
  String get migrationID => "0012_MovedAccounts";
}

/// Everything that is filled in for an alter had to fit into 64 KiB, but
/// [MAX_ALTER_FIELDS_BYTES] is more.
class MIGLongFields implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    await connection.execute(
      "ALTER TABLE `Alters` MODIFY COLUMN `Fields` MEDIUMBLOB DEFAULT NULL;",
    );
  }

  @override
  String get migrationID => "0013_LongFields";
}

/// Who was proxied last, for the bot's sticky mode. They may be deleted since.
class MIGSticky implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    await connection.execute(
      "ALTER TABLE `DiscordLinks` ADD COLUMN IF NOT EXISTS `LastAlter` VARCHAR(64) DEFAULT NULL;",
    );
  }

  @override
  String get migrationID => "0014_Sticky";
}

/// What the bot adds to names, for all Discord accounts of a person.
class MIGDiscordSettings implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `DiscordSettings` (
        `User` VARCHAR(64) NOT NULL PRIMARY KEY,
        `Tag` VARCHAR(60) NOT NULL DEFAULT '',
        `TagOn` TINYINT NOT NULL DEFAULT 1,
        `ShowPronouns` TINYINT NOT NULL DEFAULT 0,
        CONSTRAINT `FK_DiscordSettings_User` FOREIGN KEY (`User`) REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE
      ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
    ''');
  }

  @override
  String get migrationID => "0015_DiscordSettings";
}

/// Friends, and what they may see.
///
/// A friendship is two rows, as each has their own groups for the other. The
/// `Groups` are a JSON list in order of rank, and can have some that are gone.
class MIGFriends implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    const table =
        "ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci";
    const user =
        "REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE";
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `PermissionGroups` (
        `ID` VARCHAR(64) NOT NULL PRIMARY KEY,
        `User` VARCHAR(64) NOT NULL,
        `Kind` TINYINT NOT NULL DEFAULT 0,
        `Name` VARCHAR(100) NOT NULL,
        `Rules` MEDIUMTEXT NOT NULL,
        `SortOrder` INT NOT NULL DEFAULT 0,
        CONSTRAINT `FK_PermissionGroups_User` FOREIGN KEY (`User`) $user
      ) $table;
    ''');
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `Friends` (
        `User` VARCHAR(64) NOT NULL,
        `Friend` VARCHAR(64) NOT NULL,
        `Groups` TEXT NOT NULL,
        `Since` BIGINT NOT NULL,
        PRIMARY KEY (`User`, `Friend`),
        CONSTRAINT `FK_Friends_User` FOREIGN KEY (`User`) $user,
        CONSTRAINT `FK_Friends_Friend` FOREIGN KEY (`Friend`) $user
      ) $table;
    ''');
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `FriendRequests` (
        `Sender` VARCHAR(64) NOT NULL,
        `Receiver` VARCHAR(64) NOT NULL,
        `State` TINYINT NOT NULL DEFAULT 0,
        `SentAt` BIGINT NOT NULL,
        PRIMARY KEY (`Sender`, `Receiver`),
        CONSTRAINT `FK_FriendRequests_Sender` FOREIGN KEY (`Sender`) $user,
        CONSTRAINT `FK_FriendRequests_Receiver` FOREIGN KEY (`Receiver`) $user
      ) $table;
    ''');
    // Whoever is in here may not have an account on this server.
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `ImportedFriends` (
        `User` VARCHAR(64) NOT NULL,
        `Friend` VARCHAR(64) NOT NULL,
        `Name` VARCHAR(255) NOT NULL,
        `Groups` TEXT NOT NULL,
        PRIMARY KEY (`User`, `Friend`),
        CONSTRAINT `FK_ImportedFriends_User` FOREIGN KEY (`User`) $user
      ) $table;
    ''');
  }

  @override
  String get migrationID => "0016_Friends";
}

/// Whether the alters in a folder or tag are in the count that others see. Null
/// is as in the folder above.
class MIGCounted implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    for (final table in const ["Folders", "Tags"]) {
      await connection.execute(
        "ALTER TABLE `$table` ADD COLUMN IF NOT EXISTS `Counted` TINYINT DEFAULT NULL;",
      );
    }
  }

  @override
  String get migrationID => "0017_Counted";
}

/// What is behind the app, and behind the pages of alters.
class MIGBackgrounds implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    for (final table in const ["users", "Alters"]) {
      await connection.execute(
        "ALTER TABLE `$table` ADD COLUMN IF NOT EXISTS `Background` TEXT DEFAULT NULL;",
      );
    }
    // Whoever sees a banner sees these too. Above all, whoever is kept from it
    // for a single alter doesn't.
    final res = await connection.execute(
      "SELECT `ID`, `Rules` FROM `PermissionGroups`;",
    );
    for (final r in res.rows) {
      final rules = json.decode(dbString(r.colByName('Rules'), "{}")) as Map;
      final all = rules['all'] as Map? ?? const {};
      if (all['banner'] case final bool shown) {
        all.putIfAbsent("background", () => shown);
        all.putIfAbsent("app_background", () => shown);
      }
      for (final alter in (rules['alters'] as Map? ?? const {}).values) {
        if (alter['banner'] case final bool shown) {
          alter.putIfAbsent("background", () => shown);
        }
      }
      await connection.execute(
        "UPDATE `PermissionGroups` SET `Rules` = :rules WHERE `ID` = :id;",
        {"rules": json.encode(rules), "id": dbString(r.colByName('ID'))},
      );
    }
  }

  @override
  String get migrationID => "0018_Backgrounds";
}

/// Who works for Astara Studios, as Atlantis said when they were last here.
class MIGEmployees implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    await connection.execute(
      "ALTER TABLE `users` ADD COLUMN IF NOT EXISTS `Employee` TINYINT NOT NULL DEFAULT 0;",
    );
  }

  @override
  String get migrationID => "0019_Employees";
}

/// What people write about their whole system.
class MIGBio implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    await connection.execute(
      "ALTER TABLE `users` ADD COLUMN IF NOT EXISTS `Bio` TEXT DEFAULT NULL;",
    );
    // Nobody has one yet. Whoever is told how many alters there are will see
    // it, which are friends if nothing was changed.
    final res = await connection.execute(
      "SELECT `ID`, `Rules` FROM `PermissionGroups`;",
    );
    for (final r in res.rows) {
      final rules = json.decode(dbString(r.colByName('Rules'), "{}")) as Map;
      final all = rules['all'] as Map? ?? const {};
      if (all['count'] case final bool shown when !all.containsKey('bio')) {
        all['bio'] = shown;
        await connection.execute(
          "UPDATE `PermissionGroups` SET `Rules` = :rules WHERE `ID` = :id;",
          {"rules": json.encode(rules), "id": dbString(r.colByName('ID'))},
        );
      }
    }
  }

  @override
  String get migrationID => "0020_Bio";
}

/// Tags become folders at the top. They did the same, but couldn't nest.
///
/// The empty tables stay.
class MIGTagsAreFolders implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) =>
      connection.transactional((conn) async {
        for (final sql in const [
          // Who is in it goes along by foreign key.
          "UPDATE `Tags` SET `ID` = UUID() WHERE `ID` IN (SELECT `ID` FROM `Folders`);",
          // After the folders that are there.
          '''
      INSERT INTO `Folders` (`ID`, `ParentFolder`, `Name`, `UserID`, `Created`, `Modified`, `Color`, `Description`, `SortOrder`, `Counted`)
      SELECT t.`ID`, NULL, t.`Name`, t.`UserID`, UNIX_TIMESTAMP(), UNIX_TIMESTAMP(), t.`Color`, '', t.`SortOrder` + COALESCE(f.`Next`, 0), t.`Counted`
      FROM `Tags` t
      LEFT JOIN (SELECT `UserID`, MAX(`SortOrder`) + 1 AS `Next` FROM `Folders` GROUP BY `UserID`) f ON f.`UserID` = t.`UserID`;
      ''',
          "INSERT INTO `AlterFolders` (`FolderID`, `AlterID`, `SortOrder`) SELECT `TagID`, `AlterID`, `SortOrder` FROM `AlterTags`;",
          "DELETE FROM `AlterTags`;",
          "DELETE FROM `Tags`;",
        ]) {
          await conn.execute(sql);
        }
      });

  @override
  String get migrationID => "0021_TagsAreFolders";
}

/// Friends hear of requests, and of each other's fronts if both want that.
///
/// In `PushSettings`, `Switchboard` is about updates now, and `System` about
/// everything else that is announced in Atlantis.
class MIGFriendNews implements Migration {
  @override
  Future<void> execute(MySQLConnection connection) async {
    const table =
        "ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci";
    const user =
        "REFERENCES `users` (`ID`) ON DELETE CASCADE ON UPDATE CASCADE";
    await connection.execute(
      "ALTER TABLE `PushSettings` "
      "ADD COLUMN IF NOT EXISTS `Requests` TINYINT NOT NULL DEFAULT 1, "
      "ADD COLUMN IF NOT EXISTS `Fronts` TINYINT NOT NULL DEFAULT 1, "
      // Nobody's front is announced until they want that.
      "ADD COLUMN IF NOT EXISTS `ShareFronts` TINYINT NOT NULL DEFAULT 0;",
    );
    // Whether `Friend` hears of the front of `User`, and `User` of `Friend`'s.
    await connection.execute(
      "ALTER TABLE `Friends` "
      "ADD COLUMN IF NOT EXISTS `TellFront` TINYINT NOT NULL DEFAULT 1, "
      "ADD COLUMN IF NOT EXISTS `HearFront` TINYINT NOT NULL DEFAULT 0;",
    );
    // Who was fronting when it was announced last, and when to look again.
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `FrontNews` (
        `User` VARCHAR(64) NOT NULL PRIMARY KEY,
        `Told` MEDIUMTEXT NOT NULL,
        `DueAt` BIGINT DEFAULT NULL,
        KEY `IDX_FrontNews_Due` (`DueAt`),
        CONSTRAINT `FK_FrontNews_User` FOREIGN KEY (`User`) $user
      ) $table;
    ''');
    await connection.execute('''
      CREATE TABLE IF NOT EXISTS `RequestNews` (
        `Sender` VARCHAR(64) NOT NULL,
        `Receiver` VARCHAR(64) NOT NULL,
        `At` BIGINT NOT NULL,
        PRIMARY KEY (`Sender`, `Receiver`),
        CONSTRAINT `FK_RequestNews_Sender` FOREIGN KEY (`Sender`) $user,
        CONSTRAINT `FK_RequestNews_Receiver` FOREIGN KEY (`Receiver`) $user
      ) $table;
    ''');
    final fronts = <String, List<String>>{};
    final res = await connection.execute(
      "SELECT f.`User`, f.`AlterID` FROM `Fronting` f JOIN `users` u ON u.`ID` = f.`User` WHERE f.`EndTime` = 0;",
    );
    for (final r in res.rows) {
      (fronts[dbString(r.colByName('User'))] ??= []).add(
        dbString(r.colByName('AlterID')),
      );
    }
    for (final MapEntry(:key, :value) in fronts.entries) {
      await connection.execute(
        "INSERT IGNORE INTO `FrontNews` (`User`, `Told`) VALUES (:user, :told);",
        {"user": key, "told": json.encode(value)},
      );
    }
  }

  @override
  String get migrationID => "0022_FriendNews";
}

/// Handles database migrations.
class Migrator {
  /// Register migrations here, in execution order.
  static final List<Migration> _migrations = [
    MIGCreateMigrationsTable(),
    MIGInitializeDB(),
    MIGFolders(),
    MIGProxyInfo(),
    MIGAccessTokens(),
    MIGAccessTokens2(),
    MIGAuthTokens(),
    MIGAccessTokenRevocation(),
    MIGAtlantis(),
    MIGOrganize(),
    MIGDiscord(),
    MIGPush(),
    MIGMovedAccounts(),
    MIGLongFields(),
    MIGSticky(),
    MIGDiscordSettings(),
    MIGFriends(),
    MIGCounted(),
    MIGBackgrounds(),
    MIGEmployees(),
    MIGBio(),
    MIGTagsAreFolders(),
    MIGFriendNews(),
  ];

  /// Executes all pending migrations.
  ///
  /// Checks which migrations have already been executed and runs any
  /// migrations that are missing from the database.
  ///
  /// [until] stops before the migration of that ID, for tests.
  static Future<void> performMigrations(
    MySQLConnectionPool connection, {
    String? until,
  }) async {
    // Ensure the migration tracking table exists before checking migrations.
    await connection.withConnection((conn) async {
      try {
        await _migrations.first.execute(conn);
        await conn.execute(
          '''
        INSERT INTO migrations (migration)
        VALUES (:migration)
        ''',
          {'migration': _migrations.first.migrationID},
        );
      } on MigrationExecutedException {
        // Skip this migration silently.
      }

      for (final migration in _migrations.skip(1)) {
        if (migration.migrationID == until) return;
        final alreadyRun = await _migrationAlreadyRun(
          conn,
          migration.migrationID,
        );

        if (alreadyRun) {
          continue;
        }

        print("> Executing Migration: ${migration.migrationID}");
        try {
          await migration.execute(conn);
        } on MigrationExecutedException catch (_, stack) {
          print(stack);
        } catch (e) {
          // A genuine failure must not be recorded as executed, otherwise the
          // schema silently diverges. Stop startup so it can be fixed.
          print("[ERR] Migration ${migration.migrationID} failed: $e");
          rethrow;
        }

        // Mark the migration as executed.
        await conn.execute(
          '''
        INSERT INTO migrations (migration)
        VALUES (:migration)
        ''',
          {'migration': migration.migrationID},
        );
      }
    });
  }

  /// Checks whether a migration has already been executed.
  static Future<bool> _migrationAlreadyRun(
    MySQLConnection connection,
    String migrationID,
  ) async {
    final result = await connection.execute(
      '''
      SELECT migration
      FROM migrations
      WHERE migration = :migration
      LIMIT 1
      ''',
      {'migration': migrationID},
    );

    return result.rows.isNotEmpty;
  }
}
