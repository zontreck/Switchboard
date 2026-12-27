import 'dart:io';

import 'package:yaml/yaml.dart';

/// What the build number is counted from. Google Play only takes numbers above
/// all that it ever got, and those before 0.4.1 were dates, up to 1231262359.
/// It takes none above 2100000000. Don't lower this. The bot has a copy of it, in
/// bot/LibSB/LibSwitchboard.csproj.
const int buildNumberBase = 2000000000;

final RegExp _versionLine = RegExp(r'^version:[ \t]*([0-9.]+)[^\r\n]*', multiLine: true);

/// Each commit has a higher number than those that it is based on, and the same
/// one on every computer.
Future<int> _buildNumber() async {
  if (await _runGit(["rev-parse", "--is-shallow-repository"]) == "true") {
    throw Exception(
      "Not all commits are here, so the build number would be too low. Run git fetch --unshallow first.",
    );
  }
  return buildNumberBase +
      int.parse(await _runGit(["rev-list", "--count", "HEAD"]));
}

/// The branch that this is built from. Only builds from develop let people choose
/// the testing server, and see SBProject.isProduction.
///
/// Jenkins checks out a commit and no branch, and git then only says "HEAD".
Future<String> _branch() async {
  final branch = await _runGit(["rev-parse", "--abbrev-ref", "HEAD"]);
  if (branch != "HEAD") return branch;
  final env = Platform.environment;
  for (final named in [env["BRANCH_NAME"], env["GIT_BRANCH"]]) {
    if (named != null && named.isNotEmpty && named != "HEAD") {
      return named.replaceFirst(RegExp(r'^(refs/heads/|origin/)'), "");
    }
  }
  if (env.containsKey("JENKINS_URL")) {
    throw Exception(
      "Neither git nor Jenkins says what branch this is, so the app could not tell whether it is a test version.",
    );
  }
  return branch;
}

/// Whether anything was changed since the commit. The build number in
/// pubspec.yaml doesn't count, as this program writes that.
Future<bool> _isDirty(String pubspec) async {
  final changes = (await _runGit(["status", "--porcelain"]))
      .split("\n")
      .where((line) => line.trim().isNotEmpty);
  final others = changes.where((line) => !line.endsWith(" pubspec.yaml"));
  if (others.isNotEmpty) {
    print("Changed since the commit:\n${others.join("\n")}");
    return true;
  }
  if (changes.isEmpty) return false;
  String plain(String yaml) => yaml
      .replaceAll("\r\n", "\n")
      .replaceFirstMapped(_versionLine, (m) => "version: ${m[1]}")
      .trim();
  return plain(pubspec) != plain(await _runGit(["show", "HEAD:pubspec.yaml"]));
}

void main() async {
  print("Build information generator - Switchboard Edition");

  String gitBranch = await _branch();
  String gitCommitHash = await _runGit(["rev-parse", "HEAD"]);
  String commitShort = gitCommitHash.substring(0, 7);

  File pubspec = File("pubspec.yaml");
  if (!await pubspec.exists()) {
    throw Exception(
      "Pubspec.yaml file not found. This tool MUST be run from the project root.",
    );
  }
  String yamlStr = await pubspec.readAsString();
  if (!_versionLine.hasMatch(yamlStr)) {
    throw Exception("There is no version in pubspec.yaml.");
  }
  final buildNumber = await _buildNumber();
  final numbered = yamlStr.replaceFirstMapped(
    _versionLine,
    (m) => "version: ${m[1]}+$buildNumber",
  );
  if (numbered != yamlStr) await pubspec.writeAsString(numbered);
  yamlStr = numbered;
  dynamic yamlDoc = loadYaml(yamlStr);
  String pubspecVersion = yamlDoc["version"]?.toString() ?? "0.0.0";

  File pubspecBackend = File("switchboardd/pubspec.yaml");
  if (!await pubspecBackend.exists()) {
    throw Exception(
      "Pubspec.yaml file not found. This tool MUST be run from the project root.",
    );
  }
  String yamlStrBackend = await pubspecBackend.readAsString();
  dynamic yamlDocBackend = loadYaml(yamlStrBackend);
  String pubspecVersionBackend =
      yamlDocBackend["version"]?.toString() ?? "0.0.0";

  bool dirty = await _isDirty(yamlStr);

  String buildTimestamp = DateTime.now().toIso8601String();

  bool policiesEnabled = true;
  int noPol = 0;
  String termsOfService =
      "This server has elected to not use a Terms of Service.";
  String privacyPolicy = "This server has elected to not use a Privacy Policy.";
  if (!(await File("assets/tos.md").exists())) {
    noPol++;
  } else {
    termsOfService = await File("assets/tos.md").readAsString();
  }
  if (!(await File("assets/privacypolicy.md").exists())) {
    noPol++;
  } else {
    privacyPolicy = await File("assets/privacypolicy.md").readAsString();
  }

  if (noPol == 2) {
    policiesEnabled = false;
  }

  String gitTag = "untagged";
  try {
    gitTag = await _runGit([
      "describe",
      "--tags",
      "--always",
      "--dirty",
    ], expectNonZero: true);
  } catch (_) {}

  String template =
      '''
/// AUTO-GENERATED FILE - DO NOT EDIT MANUALLY
/// Generated on $buildTimestamp
/// To regenerate, build and run 'cli/generate_build_inf.dart'

class SBProject {
  static const String BRANCH = '${_escapeSingleQuotes(gitBranch)}';
  static const String COMMIT_SHORT = '${_escapeSingleQuotes(commitShort)}';
  static const String COMMIT = '${_escapeSingleQuotes(gitCommitHash)}';
  static const String PUBSPEC_VERSION = '${_escapeSingleQuotes(pubspecVersion)}';
  static const String BUILD_TIMESTAMP = '${_escapeSingleQuotes(buildTimestamp)}';
  /// DO NOT USE outside of the switchboardd project, this value will mean nothing elsewhere.
  static const String BACKEND_VERSION = '${_escapeSingleQuotes(pubspecVersionBackend)}';
  /// DO NOT USE outside of the switchboardd project, this value will mean nothing elsewhere.
  static const String BACKEND_TOS = \'\'\'${_escapeSingleQuotes(termsOfService)}\'\'\';
  /// DO NOT USE outside of the switchboardd project, this value will mean nothing elsewhere.
  static const String BACKEND_PRIVACY = \'\'\'${_escapeSingleQuotes(privacyPolicy)}\'\'\';
  static const bool BACKEND_POLICIES_ENABLED = $policiesEnabled;

  /// Indicates whether the project is being run from a development/modified codebase.
  ///
  /// This is so we can display a warning/disclaimer to the user that the app was built from modified code, and may not be an official build.
  static const bool DIRTY = $dirty;

  static const String TAG = '${_escapeSingleQuotes(gitTag)}';


  static String get versionString =>
      \'\'\'
Version: \$PUBSPEC_VERSION
Commit: \$COMMIT
Branch: \$BRANCH
Production: \$isProduction
\'\'\';


  static bool get isProduction => BRANCH == 'master' && !DIRTY;

  static Map<String, dynamic> toJson() {
    return {
      "branch": BRANCH,
      "commit": COMMIT,
      "short_commit": COMMIT_SHORT,
      "version": PUBSPEC_VERSION,
      "build_timestamp": BUILD_TIMESTAMP,
    };
  }

  @override
  String toString() {
    return versionString;
  }
}
''';

  await File("lib/dart/sbproj.dart").writeAsString(template);
  await File("switchboardd/lib/dart/sbproj.dart").writeAsString(template);
  print("Version $pubspecVersion, branch $gitBranch${dirty ? ", modified" : ""}");
  print(
    ">> /!\\ Saved SBProject to lib/dart/sbproj.dart & switchboardd/lib/dart/sbproj.dart /!\\",
  );
}

Future<String> _runGit(List<String> args, {bool expectNonZero = false}) async {
  var res = await Process.run("git", args);
  if ((expectNonZero && res.exitCode == 0) ||
      (!expectNonZero && res.exitCode != 0)) {
    throw Exception("Git command failed: ${res.stderr}");
  }

  return res.stdout.toString().trim();
}

String _escapeSingleQuotes(String input) => input.replaceAll("'", "\\'");
