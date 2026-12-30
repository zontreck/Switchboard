import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/theme.dart';

/// Turns off what moves a lot.
class AccessibilitySettings extends StatefulWidget {
  const AccessibilitySettings({super.key});

  @override
  State<StatefulWidget> createState() => _AccessibilityState();
}

class _AccessibilityState extends State<AccessibilitySettings> {
  Widget _switch(
    IconData icon,
    String title,
    String text,
    bool value,
    void Function(bool on)? set,
  ) => Toggle(
    secondary: Icon(icon),
    title: Text(title),
    subtitle: Text(text),
    value: value,
    onChanged: set == null
        ? null
        : (on) {
            setState(() => set(on));
            setAppSettings();
          },
  );

  @override
  Widget build(BuildContext context) {
    final ms = MemoryState.A;
    return SimplePage(
      title: "Accessibility",
      children: [
        Section(
          title: "Seal of Astara",
          children: [
            _switch(
              Icons.broken_image,
              "Turn off the shatter animation",
              "Tapping a seal no longer breaks the app to pieces. The seal is "
                  "only drawn anew, in its place",
              ms.disableSealShatter || ms.disableSealAnimation,
              ms.disableSealAnimation
                  ? null
                  : (on) => ms.disableSealShatter = on,
            ),
            _switch(
              Icons.motion_photos_off,
              "Turn off the seal animation",
              "Seals never move, and tapping them does nothing",
              ms.disableSealAnimation,
              (on) => ms.disableSealAnimation = on,
            ),
          ],
        ),
        Section(
          title: "Fronting",
          children: [
            _switch(
              Icons.flare,
              "Turn off the fronting glow animations",
              "Also in the appearance settings",
              ms.disableGlowAnimations,
              (on) => ms.disableGlowAnimations = on,
            ),
          ],
        ),
      ],
    );
  }
}
