class ServerErrorCodes {
  /// User does not exist in the database
  ///
  /// Code: E1A00
  static const String error_no_such_user = "E1A00";

  /// Generic authentication failure
  ///
  /// Code: E1A01
  static const String error_authentication_failed = "E1A01";

  /// Required request parameters are missing or malformed
  ///
  /// Code: E0B00
  static const String error_bad_request = "E0B00";

  /// The HTTP method is not supported on this endpoint
  ///
  /// Code: E0B01
  static const String error_method_not_allowed = "E0B01";

  /// Request body exceeds the allowed size
  ///
  /// Code: E0B02
  static const String error_payload_too_large = "E0B02";

  /// Account is banned
  ///
  /// Code: E1A03
  static const String error_account_banned = "E1A03";

  /// Caller lacks the account level required for this action
  ///
  /// Code: E1A04
  static const String error_insufficient_privileges = "E1A04";

  /// The requested resource does not exist, or is not owned by the caller
  ///
  /// Code: E3A00
  static const String error_not_found = "E3A00";

  /// The caller does not own the resource
  ///
  /// Code: E3A01
  static const String error_access_denied = "E3A01";

  /// System fields cannot be deleted
  ///
  /// Code: E3A03
  static const String error_system_field = "E3A03";

  /// Moving a folder into itself or one of its descendants
  ///
  /// Code: E3A04
  static const String error_folder_cycle = "E3A04";

  /// Atlantis, which keeps the accounts, could not be asked. Try again later.
  ///
  /// Code: E2A03
  static const String error_auth_unavailable = "E2A03";

  /// A Discord link code or confirmation is wrong or has expired
  ///
  /// Code: E4A00
  static const String error_bad_code = "E4A00";

  /// Too many of something, or too many attempts
  ///
  /// Code: E0B03
  static const String error_too_many = "E0B03";

  /// Unexpected server-side failure
  ///
  /// Code: E9F00
  static const String error_internal = "E9F00";

  /// No error code, but generic failure
  ///
  /// Blank reason code only is error when there is a success failure.
  /// No Code
  static const String error_generic = "";
}
