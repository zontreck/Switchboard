import 'package:libac_dart/utils/uuid/UUID.dart';
import 'package:switchboardd/errors.dart';
import 'package:switchboardd/network.dart';
import 'package:switchboardd/server/context.dart';

/// /field/{id}
///
/// - GET    /field/{id}                      one of the user's fields
/// - POST   /field/new {name, type, order}   create a field
/// - POST   /field/{id} {name, type, order}  update a field (system field types are locked)
/// - DELETE /field/{id}                      delete a non-system field
Future<void> handleField(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  final arg = ctx.pathArg;
  if (arg == null || arg.isEmpty) throw RequestError("Field must not be null");

  switch (ctx.method) {
    case "GET":
      {
        final id = jsUUID(arg);
        final field = id == null ? null : await getUserField(ctx.pool, auth.id, id);
        if (field == null) throw RequestError(ServerErrorCodes.error_not_found);
        ctx.sendData(field.encode());
        return;
      }

    case "DELETE":
      {
        final id = jsUUID(arg);
        final field = id == null ? null : await getUserField(ctx.pool, auth.id, id);
        if (field == null) throw RequestError(ServerErrorCodes.error_not_found);
        if (field.fieldType.value() < 0) {
          throw RequestError(
            "Cannot delete a system field. It is required for proper functionality.",
          );
        }
        await ctx.pool.execute(
          "DELETE FROM `Fields` WHERE `User` = :user AND `ID` = :id;",
          {"user": auth.id.toString(), "id": id.toString()},
        );
        ctx.sendOk("Field Deleted");
        return;
      }

    case "POST":
      {
        final name = jsString(ctx.body['name']);
        int? type = jsInt(ctx.body['type']);
        final order = jsInt(ctx.body['order']) ?? 0;
        if (name == null || name.isEmpty || name.length > 255 || type == null) {
          throw RequestError(ServerErrorCodes.error_bad_request);
        }

        if (arg == "new") {
          // Negative types are reserved for system fields.
          if (type < 0) throw RequestError(ServerErrorCodes.error_bad_request);
          final id = UUID.v4();
          await ctx.pool.execute(
            "INSERT INTO `Fields` (`User`, `ID`, `FieldName`, `FieldType`, `SortOrder`) VALUES (:user, :id, :name, :type, :order);",
            {
              "user": auth.id.toString(),
              "id": id.toString(),
              "name": name,
              "type": type,
              "order": order,
            },
          );
          ctx.sendData({
            "id": id.toString(),
            "name": name,
            "type": type,
            "order": order,
          }, reason: "Field Updated");
          return;
        }

        final id = jsUUID(arg);
        final existing = id == null
            ? null
            : await getUserField(ctx.pool, auth.id, id);
        if (existing == null) throw RequestError(ServerErrorCodes.error_not_found);

        final existingType = existing.fieldType.value();
        if (existingType < 0) {
          type = existingType; // System field types cannot change.
        } else if (type < 0) {
          throw RequestError(ServerErrorCodes.error_bad_request);
        }

        await ctx.pool.execute(
          "UPDATE `Fields` SET `FieldName` = :name, `FieldType` = :type, `SortOrder` = :order WHERE `User` = :user AND `ID` = :id;",
          {
            "user": auth.id.toString(),
            "id": id.toString(),
            "name": name,
            "type": type,
            "order": order,
          },
        );
        ctx.sendData({
          "id": id.toString(),
          "name": name,
          "type": type,
          "order": order,
        }, reason: "Field Updated");
        return;
      }

    default:
      throw RequestError(ServerErrorCodes.error_method_not_allowed);
  }
}
