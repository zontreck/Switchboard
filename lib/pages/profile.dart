import 'package:material_ui/material_ui.dart';
import 'package:libacflutter/utils/colorHelpers.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:switchboard/dart/atlantis.dart';
import 'package:switchboard/dart/codecs/octocon_format.dart';
import 'package:switchboard/dart/organize.dart';
import 'package:switchboard/dart/storage.dart';
import 'package:switchboard/pages/color_list.dart';
import 'package:switchboard/pages/elements.dart';
import 'package:switchboard/pages/organize.dart';
import 'package:switchboard/pages/progress_bar.dart';
import 'package:switchboard/pages/seal_field.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';
import 'package:switchboardd/payloads.dart';

/// The banner with the avatar on its edge. They can be tapped if there is
/// something to do then.
class ProfileHeader extends StatelessWidget {
  final String? avatar;
  final String? banner;
  final Color? color;
  final void Function()? onAvatar;
  final void Function()? onBanner;
  const ProfileHeader({
    super.key,
    required this.avatar,
    required this.banner,
    this.color,
    this.onAvatar,
    this.onBanner,
  });

  @override
  Widget build(BuildContext context) {
    const size = 112.0;
    final plain = ColoredBox(
      color: color ?? Theme.of(context).colorScheme.surfaceContainerHigh,
    );
    Widget badge(IconData icon) => Container(
      padding: const EdgeInsets.all(6),
      decoration: const BoxDecoration(
        color: Colors.black54,
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 18, color: Colors.white),
    );
    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: size / 2),
          child: Semantics(
            button: onBanner != null,
            label: "Banner",
            child: GestureDetector(
              onTap: onBanner,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(RADIUS),
                child: AspectRatio(
                  aspectRatio: 3,
                  child: banner == null
                      ? plain
                      : Image.network(
                          banner!,
                          fit: BoxFit.cover,
                          excludeFromSemantics: true,
                          errorBuilder: (_, _, _) => plain,
                        ),
                ),
              ),
            ),
          ),
        ),
        if (onBanner != null)
          Positioned(
            top: 8,
            right: 8,
            child: IgnorePointer(child: badge(Icons.edit)),
          ),
        Positioned(
          left: 16,
          bottom: 0,
          child: Semantics(
            button: onAvatar != null,
            label: "Avatar",
            child: GestureDetector(
              onTap: onAvatar,
              child: Stack(
                children: [
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: AlterImage(
                      address: avatar,
                      size: size - 8,
                      radius: 20,
                    ),
                  ),
                  if (onAvatar != null)
                    Positioned(right: 4, bottom: 4, child: badge(Icons.edit)),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// What somebody wrote in Markdown, to read.
class MarkdownText extends StatelessWidget {
  final String text;
  const MarkdownText(this.text, {super.key});

  @override
  Widget build(BuildContext context) => DarkMarkdown(
    child: MarkdownBlock(
      data: withoutOctoconImages(text),
      config: MarkdownConfig.darkConfig,
    ),
  );
}

/// Everything about an alter, to read.
class AlterProfile extends StatelessWidget {
  final Alter alter;
  final SystemData system;

  /// The folders it is in, if not those in [system].
  final Set<String>? groups;

  /// Below the name.
  final Widget? actions;
  const AlterProfile({
    super.key,
    required this.alter,
    required this.system,
    this.groups,
    this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final all = system.organization;
    final inside = groups == null
        ? all.containing(alter.id.toString())
        : [
            for (final g in all.folders)
              if (groups!.contains(g.id)) g,
          ];
    final color = system.color(alter);
    final pronouns = system.pronouns(alter);
    final front = system.fronting[alter.id.toString()];
    final look = _seal();
    Widget? seal(SealPlace place) => look?.place != place
        ? null
        : Padding(
            padding: EdgeInsets.only(
              top: place == SealPlace.top ? 0 : 24,
              bottom: place == SealPlace.top ? 24 : 0,
            ),
            child: Align(
              alignment: look!.side.alignment,
              child: SealView(look),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ?seal(SealPlace.top),
        ProfileHeader(
          avatar: alter.avatarAddress,
          banner: alter.bannerAddress,
          color: color == null ? null : ColorFromList(color),
        ),
        const SizedBox(height: 16),
        Text(alter.name, style: theme.textTheme.headlineSmall),
        if (pronouns.isNotEmpty)
          Text(
            pronouns,
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
        if (front != null) FrontTimer(since: front.front.start),
        ?seal(SealPlace.name),
        if (actions != null)
          Padding(padding: const EdgeInsets.only(top: 16), child: actions),
        for (final field in [
          ...system.fields,
        ]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)))
          if (field.fieldType == ServerFieldType.Seal)
            ?seal(SealPlace.fields)
          else if (_value(field) case final value?)
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    field.fieldName,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  value,
                ],
              ),
            ),
        if (alter.proxies.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Text(
              "Proxies: ${alter.proxies.join("   ")}",
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (inside.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final g in inside)
                  Tag(g.name, icon: Icons.folder, iconColor: groupColor(g)),
              ],
            ),
          ),
        ?seal(SealPlace.bottom),
      ],
    );
  }

  /// Null if there is none. Only employees of Astara Studios can have it.
  SealLook? _seal() {
    if (!(system.employee ?? Atlantis.A.isEmployee)) return null;
    final field = system.fields
        .where((f) => f.fieldType == ServerFieldType.Seal)
        .firstOrNull;
    if (field == null) return null;
    final look = SealLook.read(
      alter.getDataByFieldID(field.fieldID).data["data"],
    );
    return look.on ? look : null;
  }

  /// Null if there is nothing to show.
  Widget? _value(ServerField field) {
    final value = alter.getDataByFieldID(field.fieldID).data["data"];
    if (value == null || value == "") return null;
    switch (field.fieldType) {
      // These two are shown above.
      case ServerFieldType.Pronouns:
      case ServerFieldType.ColorSys:
        return null;
      case ServerFieldType.Markdown:
      case ServerFieldType.Description:
        if (value is List) return null;
        return MarkdownText("$value");
      case ServerFieldType.Color:
        if (value is! List || value.length != 4) return null;
        return CircleAvatar(
          backgroundColor: ColorFromList([
            for (final v in value) (v as num).round(),
          ]),
        );
      case ServerFieldType.ColorList:
        final colors = ColorList.read(
          alter.getDataByFieldID(field.fieldID).data,
        );
        return colors.rows.isEmpty ? null : ColorRows(colors);
      case ServerFieldType.ProgressBar:
        if (value is! List || value.isEmpty) return null;
        return ProgressView(Progress.read(value));
      case ServerFieldType.Date:
        if (value is! num) return null;
        final d = DateTime.fromMillisecondsSinceEpoch(value.round() * 1000);
        return Text("${d.month}/${d.day}/${d.year}");
      case ServerFieldType.Boolean:
        // It is of another type if that of the field was changed.
        if (value is! bool) return null;
        return Text(value ? "Yes" : "No");
      default:
        if (value is List) return null;
        return SelectableText("$value");
    }
  }
}
