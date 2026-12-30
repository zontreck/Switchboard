import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/images.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/support.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';
import 'package:url_launcher/url_launcher.dart';

/// Where people subscribe to support the development, and change or end that.
/// Says what it gives, and what not, before anything can be bought.
class SupportUsPage extends StatefulWidget {
  /// Null in a copy that didn't come from a store.
  final Support? support;
  const SupportUsPage({super.key, required this.support});

  @override
  State<StatefulWidget> createState() => _SupportUsState();
}

class _SupportUsState extends State<SupportUsPage> {
  late final AppLifecycleListener _lifecycle;
  List<SupportOffer>? _offers;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    // They may come back from where the store lets them cancel.
    _lifecycle = AppLifecycleListener(onResume: widget.support?.refresh);
    widget.support?.refresh();
    _load();
    Atlantis.A.checkAccount();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_offers != null) setState(() => _offers = null);
    final offers = await widget.support?.offers();
    if (mounted) setState(() => _offers = offers);
  }

  Future<void> _open(Uri page) async {
    final opened = await launchUrl(
      page,
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!opened && mounted) {
      showMessage(context, "This couldn't be opened: $page");
    }
  }

  Future<void> _restore() async {
    setState(() => _checking = true);
    await widget.support!.refresh();
    if (!mounted) return;
    setState(() => _checking = false);
    final active = widget.support!.active;
    showMessage(
      context,
      active == null
          ? "No subscription was found in $storeName."
          : "Found: ${supportTiers[active]}. Thank you!",
    );
  }

  Widget _link(IconData icon, String title, Uri page, [String? text]) =>
      ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: text == null ? null : Text(text),
        trailing: const Icon(Icons.open_in_new, size: 18),
        onTap: () => _open(page),
      );

  Widget _tier(SupportOffer offer, Support support) {
    final mine = offer.id == support.active;
    return ListTile(
      selected: mine,
      leading: Icon(mine ? Icons.favorite : Icons.favorite_border),
      title: Text(offer.name),
      subtitle: Text(
        Atlantis.A.isEmployee
            ? "${offer.price} per month"
            : "${offer.price} per month\n"
                  "${toBeginningOfSentence(Images.describe(Images.limits[offer.id]))}",
      ),
      trailing: mine
          ? const Text("Yours now")
          : FilledButton.tonal(
              style: tonalStyle,
              onPressed: support.isBuying ? null : () => support.choose(offer),
              child: Text(support.active == null ? "Subscribe" : "Change"),
            ),
    );
  }

  List<Widget> _store(Support support) {
    final theme = Theme.of(context);
    final offers = _offers;
    final active = support.active;
    return [
      if (offers == null)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        )
      else if (offers.isEmpty)
        Notice(
          icon: Icons.cloud_off,
          text: "The subscriptions can't be loaded from $storeName right now.",
          button: "Try again",
          onPressed: _load,
        )
      else
        Section(
          title: active == null
              ? "Monthly subscription"
              : "Thank you for your support!",
          children: [for (final o in offers) _tier(o, support)],
        ),
      if (support.problem case final problem?)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Text(
            problem,
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ),
      Section(
        title: "Your subscription",
        children: [
          _link(
            Icons.manage_accounts,
            "Manage or cancel",
            manageAddress(active),
            "In $storeName",
          ),
          ListTile(
            leading: const Icon(Icons.refresh),
            title: const Text("Restore purchase"),
            subtitle: const Text("If you subscribed but it doesn't show here"),
            enabled: !_checking,
            onTap: _restore,
          ),
        ],
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Text(
          "The subscription is charged to your account in $storeName. It "
          "renews every month until you cancel it, at least 24 hours before "
          "the month ends. "
          "If you change it, a larger one starts right away, and a "
          "smaller one with the next renewal. Deleting your account or the app doesn't cancel it.",
          style: theme.textTheme.bodySmall,
        ),
      ),
      Wrap(
        spacing: 8,
        children: [
          TextButton(
            onPressed: () => Navigator.pushNamed(context, "/tos"),
            child: const Text("Terms of Service"),
          ),
          TextButton(
            onPressed: () => Navigator.pushNamed(context, "/privacy"),
            child: const Text("Privacy Policy"),
          ),
          if (Capabilities.isApple)
            TextButton(
              onPressed: () => _open(
                Uri.parse(
                  "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/",
                ),
              ),
              child: const Text("Apple's terms of use"),
            ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final support = widget.support;
    return ListenableBuilder(
      listenable: Listenable.merge([support, Atlantis.A.employee]),
      builder: (context, _) => SimplePage(
        title: "Support Us",
        children: [
          if (Atlantis.A.isEmployee)
            Section(
              title: "You're on the team",
              children: [
                ListTile(
                  leading: const Icon(Icons.badge),
                  title: const Text("You already have unlimited images"),
                  subtitle: Text(
                    "As an employee of Astara Studios, you can have "
                    "${Images.describe(null)}, as part of working on the "
                    "team. You can still "
                    "${support == null ? "donate" : "subscribe"} if you "
                    "really want to, but it gives you no extra benefit.",
                  ),
                ),
              ],
            ),
          // What it says about limits isn't true for employees.
          if (support == null || !Atlantis.A.isEmployee)
            Section(
              title: "Support the development of Switchboard",
              children: support != null
                  ? [
                      ListTile(
                        leading: const Icon(Icons.photo_library),
                        title: const Text("Room for more images"),
                        subtitle: Text(
                          "Without a subscription, you can have "
                          "${Images.describe(Images.limits[null])}, such as "
                          "banners. Each tier gives you more of both in the "
                          "apps that you get from $storeName.",
                        ),
                      ),
                      const ListTile(
                        leading: Icon(Icons.volunteer_activism),
                        title: Text("The rest is support for us"),
                        subtitle: Text(
                          "Everything else in Switchboard is free for everyone, "
                          "without ads. If you stop subscribing or choose a "
                          "smaller tier, you keep all your images, but can only "
                          "add more once you are below the limit.",
                        ),
                      ),
                    ]
                  : [
                      const ListTile(
                        leading: Icon(Icons.volunteer_activism),
                        title: Text("This is a donation"),
                        subtitle: Text(
                          "You get no features or functionality in exchange. "
                          "This copy of Switchboard has everything, and no limit "
                          "on images. Donations don't lift the limit in the "
                          "apps from the App Store and Google Play, which have "
                          "a subscription for that.",
                        ),
                      ),
                    ],
            ),
          if (support != null)
            ..._store(support)
          else
            Section(
              title: "Support us each month",
              children: [
                _link(
                  Icons.favorite,
                  "Patreon",
                  Uri.parse("https://patreon.com/AstaraStudios"),
                  "Subscribe, change or cancel there",
                ),
                _link(
                  Icons.local_cafe,
                  "Ko-fi",
                  Uri.parse("https://ko-fi.com/zontreck"),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

String toBeginningOfSentence(String s) => s[0].toUpperCase() + s.substring(1);
