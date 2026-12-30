import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:url_launcher/url_launcher_string.dart';

/// Where to report bugs and ask for features.
const String BUGVAULT_URL = "https://bugvault.zontreck.com";

/// What every page of the website has around it: the menu at the side, or, on
/// phones, behind a button, with the policies at the bottom.
class SBWebPage extends StatelessWidget {
  final Widget child;
  const SBWebPage({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final mobile = MediaQuery.of(context).size.width < 800;
    final content = SingleChildScrollView(child: child);
    return Scaffold(
      drawer: mobile ? Drawer(child: SBWebBar()) : null,
      appBar: mobile ? AppBar(title: const Text("Switchboard")) : null,
      bottomNavigationBar: mobile
          ? const Material(
              color: Color(0xff191b1c),
              child: SafeArea(top: false, child: SBWebPolicies()),
            )
          : null,
      body: mobile
          ? content
          : Row(
              children: [
                SizedBox(width: 280, child: SBWebBar()),
                Expanded(child: content),
              ],
            ),
    );
  }
}

/// Links to the policies, which are pages of their own: see
/// cli/website_policies.dart.
class SBWebPolicies extends StatelessWidget {
  final double fontSize;
  const SBWebPolicies({super.key, this.fontSize = 15});

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.center,
    children: [
      for (final (title, path) in const [
        ("Privacy Policy", "privacy"),
        ("Terms of Service", "tos"),
      ])
        Semantics(
          link: true,
          child: TextButton(
            onPressed: () =>
                launchUrlString("https://systemswitchboard.com/$path/"),
            child: Text(
              title,
              style: TextStyle(
                color: const Color(0xffe6e8e3),
                fontSize: fontSize,
                fontFamily: "ptsans",
                decoration: TextDecoration.underline,
                decorationColor: const Color(0xffe6e8e3),
              ),
            ),
          ),
        ),
    ],
  );
}

/// At the end of every page.
class SBWebFooter extends StatelessWidget {
  const SBWebFooter({super.key});

  @override
  Widget build(BuildContext context) => const Column(
    spacing: 16,
    children: [
      SBWebPolicies(fontSize: 20),
      Text(
        "©️ Copyright Astara Studios 2026",
        textAlign: TextAlign.center,
        style: TextStyle(
          fontFamily: "unitblock",
          fontSize: 28,
          color: Color(0xff00a9a9),
        ),
      ),
    ],
  );
}

class SBWebBar extends StatelessWidget {
  TextStyle sidebarStyle = TextStyle(
    color: Color(0xffe6e8e3),
    fontSize: 32,
    fontFamily: "merriweather",
    fontWeight: FontWeight.bold,
  );
  TextStyle sidebarStyleReg = TextStyle(
    color: Color(0xffe6e8e3),
    fontSize: 16,
    fontFamily: "nixieone",
  );

  SBWebBar({super.key});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xff191b1c),
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                children: [
                  const SizedBox(height: 50),
                  Image.asset(
                    "webassets/Switchboard_Logo_6-30-26.png",
                    width: 50,
                    height: 50,
                  ),
                  const SizedBox(height: 50),
                  Text("Switchboard", style: sidebarStyle),
                  Text(
                    "Site Version: \n${MemoryState.A.applicationVersion}",
                    style: sidebarStyleReg,
                  ),
                  const SizedBox(height: 50),
                  ListTile(
                    title: Text("Home", style: sidebarStyleReg),
                    onTap: () => {popUntil("/", context)},
                  ),
                  ListTile(
                    title: Text("Help Support Us", style: sidebarStyleReg),
                    onTap: () {
                      Navigator.pushNamed(context, "/support");
                    },
                  ),
                  ListTile(
                    title: Text("Features", style: sidebarStyleReg),
                    onTap: () {
                      Navigator.pushNamed(context, "/features");
                    },
                  ),
                  ListTile(
                    title: Text("FAQ & Tutorials", style: sidebarStyleReg),
                    onTap: () {
                      Navigator.pushNamed(context, "/faq");
                    },
                  ),
                  ListTile(
                    title: Text("About Us", style: sidebarStyleReg),
                    onTap: () {
                      Navigator.pushNamed(context, "/about");
                    },
                  ),
                  ListTile(
                    title: Text(
                      "Report Bugs & Request Features",
                      style: sidebarStyleReg,
                    ),
                    onTap: () {
                      launchUrlString(BUGVAULT_URL);
                    },
                  ),
                  ListTile(
                    title: Text(
                      "Astara Studios Patreon",
                      style: sidebarStyleReg,
                    ),
                    onTap: () {
                      launchUrlString("https://patreon.com/AstaraStudios");
                    },
                  ),
                  ListTile(
                    title: Text("Ko-Fi", style: sidebarStyleReg),
                    onTap: () {
                      launchUrlString("https://ko-fi.com/zontreck");
                    },
                  ),
                  ListTile(
                    title: Text("Discord", style: sidebarStyleReg),
                    onTap: () {
                      launchUrlString("https://discord.gg/gtd9JAgYVM");
                    },
                  ),
                ],
              ),
            ),
          ),
          // Always in sight, however small the window is.
          const Divider(height: 1),
          const SafeArea(
            top: false,
            child: Padding(padding: EdgeInsets.all(8), child: SBWebPolicies()),
          ),
        ],
      ),
    );
  }
}
