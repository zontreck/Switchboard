import 'package:switchboardd/server/context.dart';

/// GET /auth/check: who the token is for, and what it may do.
///
/// Signing in, passwords and tokens are all Atlantis' business.
Future<void> handleAuthCheck(RequestContext ctx) async {
  final auth = ctx.requireLogin();
  ctx.sendData({
    "user": auth.id.toString(),
    "username": auth.username,
    "access": auth.access.name,
    "admin": auth.isAdmin,
  });
}
