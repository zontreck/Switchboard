// Puts the privacy policy and the terms onto the website, at /privacy and /tos:
//
//   dart run cli/website_policies.dart build/web
//
// They are pages of their own and not part of the Flutter site, so that the app
// stores, search engines and old browsers can read them. The text is the one
// that the app shows, from assets/.

import 'dart:convert';
import 'dart:io';

import 'package:markdown/markdown.dart';

const pages = [
  (path: "privacy", title: "Privacy Policy", text: "assets/privacypolicy.md"),
  (path: "tos", title: "Terms of Service", text: "assets/tos.md"),
];

void main(List<String> args) {
  if (args.length != 1 || !File("${args.first}/index.html").existsSync()) {
    stderr.writeln("Say where the built website is, such as build/web");
    exit(1);
  }
  for (final page in pages) {
    final file = File("${args.first}/${page.path}/index.html");
    file.createSync(recursive: true);
    file.writeAsStringSync(
      policyPage(page.title, File(page.text).readAsStringSync()),
    );
    stdout.writeln("Wrote ${file.path}");
  }
}

String policyPage(String title, String text) {
  final body = markdownToHtml(text, extensionSet: ExtensionSet.commonMark);
  final name = const HtmlEscape().convert(title);
  return '''
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>$name - Switchboard</title>
  <link rel="icon" type="image/png" href="/favicon.png">
  <style>
    body {
      background: #13121f; color: #e6e8e3; margin: 0 auto; max-width: 720px;
      padding: 24px 20px 80px; font: 17px/1.6 system-ui, sans-serif;
      overflow-wrap: break-word;
    }
    h1, h2, h3 { color: #a2c4c9; line-height: 1.25; }
    h2 { margin-top: 2em; }
    a { color: #b3a8ff; }
    nav { display: flex; flex-wrap: wrap; gap: 8px 24px; }
    li { margin: .4em 0; }
  </style>
</head>
<body>
  <nav>
    <a href="/">Switchboard</a>
${[for (final p in pages) '    <a href="/${p.path}/">${p.title}</a>'].join("\n")}
  </nav>
  <main>
    <h1>$name</h1>
$body  </main>
</body>
</html>
''';
}
