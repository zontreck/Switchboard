import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/pages/friends.dart';
import 'package:switchboard/pages/permissions.dart';
import 'package:switchboard/pages/settings_categories/notifications.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/pages/FirstRunPage.dart';
import 'package:switchboard/pages/aboutPage.dart';
import 'package:switchboard/pages/mainPage.dart';
import 'package:switchboard/pages/editAlter.dart';
import 'package:switchboard/pages/settings_categories/alterList.dart';
import 'package:switchboard/pages/settings_categories/appearance.dart';
import 'package:switchboard/pages/settings_categories/development.dart';
import 'package:switchboard/pages/settings_categories/exportPage.dart';
import 'package:switchboard/pages/settings_categories/editFields.dart';
import 'package:switchboard/pages/settings_categories/fontPage.dart';
import 'package:switchboard/pages/settings_categories/glowPresets.dart';
import 'package:switchboard/pages/settings_categories/glowSettingsPage.dart';
import 'package:switchboard/pages/loginPage.dart';
import 'package:switchboard/pages/settings_categories/3pSettings.dart';
import 'package:switchboard/pages/policyPages.dart';
import 'package:switchboard/pages/settings_categories/progressDisplayPage.dart';
import 'package:switchboard/pages/registerPage.dart';
import 'package:switchboard/pages/settings.dart';
import 'package:switchboard/pages/supportUs.dart';
import 'package:switchboard/support.dart';
import 'package:switchboard/pages/settings_categories/account.dart';
import 'package:switchboard/pages/settings_categories/bio.dart';
import 'package:switchboard/pages/settings_categories/discord.dart';
import 'package:switchboard/pages/settings_categories/system_tag.dart';
import 'package:switchboard/pages/settings_categories/tokens.dart';
import 'package:switchboard/pages/images.dart';
import 'package:switchboard/pages/organize.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/session.dart';
import 'package:switchboard/pages/settings_categories/accessibility.dart';
import 'package:switchboard/pages/shatter.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboard/pages/settings_categories/text_overflow.dart';
import 'package:switchboardd/network.dart';

class Switchboard extends StatefulWidget {
  static void Function() rebuild = () {
    print("Dummy rebuild function invoked too soon");
  };

  const Switchboard({super.key});

  @override
  State<StatefulWidget> createState() {
    return _switchboard();
  }
}

class _switchboard extends State<Switchboard> {
  @override
  void initState() {
    super.initState();
    watchSession();
  }

  void rebuild() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    Switchboard.rebuild = rebuild;
    NetworkCaches.onInvalidate = () {
      systemChanged.value++;
      rebuild();
    };
    return ListenableBuilder(
      listenable: Listenable.merge([
        customFontNotifier,
        MemoryState.A.background,
      ]),
      builder: (ctx, _) {
        return MaterialApp(
          title: "Switchboard",
          navigatorKey: navigatorKey,
          theme: getApplicationTheme(),
          localizationsDelegates: widgetPackages,
          builder: (_, child) => ShatterStage(child: child!),
          initialRoute: "/onboarding/0",
          routes: {
            "/onboarding/0": (ctx) => FirstRunPage(),
            "/onboarding/1": (ctx) => OnboardingServerSelection(),
            "/onboarding/2": (ctx) => OnboardingTermsOfServicePage(),
            "/onboarding/3": (ctx) => OnboardingPrivacyPolicyPage(),
            "/login": (ctx) => SBLoginPage(),
            "/support": (ctx) => SupportUsPage(support: Support.A),
            "/about": (ctx) => SBAboutPage(),
            "/register": (ctx) => SBRegisterPage(),
            "/privacy": (ctx) => PrivacyPolicyPage(),
            "/tos": (ctx) => TermsOfServicePage(),
            "/settings": (ctx) => SettingsPage(),
            "/settings/font": (ctx) => FontPage(),
            "/settings/appearance": (ctx) => AppearanceSettings(),
            "/settings/accessibility": (ctx) => AccessibilitySettings(),
            "/settings/list": (ctx) => AlterListSettings(),
            "/settings/notifications": (ctx) => NotificationSettings(),
            "/settings/developer": (ctx) => DevelopmentSettings(),
            "/settings/appearance/overflow": (ctx) => TextOverflowSettings(),
            "/settings/account": (ctx) => AccountSettings(),
            "/settings/account/tokens": (ctx) => TokensPage(),
            "/settings/account/discord": (ctx) => DiscordPage(),
            "/settings/account/tag": (ctx) => SystemTagPage(),
            "/settings/account/bio": (ctx) => BioPage(),
            "/images": (ctx) => ImagesPage(),
            "/organize": (ctx) => OrganizePage(),
            "/friends": (ctx) => FriendsPage(),
            "/groups": (ctx) => AccessGroupsPage(),
            "/settings/account/fields": (ctx) => EditFieldsPage(),
            "/settings/account/export": (ctx) => ExportPage(),
            "/settings/3pjson": (ctx) => ThirdPartyImport(),
            "/settings/3p/migrate": (ctx) => ThirdPartyMigrationProgress(),
            "/settings/glow": (ctx) => GlowSettingsPage(),
            "/settings/glow/presets": (ctx) => GlowPresets(),
            "/account": (ctx) => AccountPage(),
            "/editAlter": (ctx) => EditAlterPage(),
          },
        );
      },
    );
  }
}
