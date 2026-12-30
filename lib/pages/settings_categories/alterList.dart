import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';

/// What goes where in the list of alters. See [ListOptions].
class AlterListSettings extends StatefulWidget {
  const AlterListSettings({super.key});

  @override
  State<StatefulWidget> createState() => _AlterListState();
}

class _AlterListState extends State<AlterListSettings> {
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
    final hidden = ms.foldersHidden;
    final folders = !ms.groupsAsButtons && !hidden;
    return SimplePage(
      title: "Alters list",
      children: [
        Section(
          title: "Folders",
          children: [
            _switch(
              Icons.folder_off,
              "Hide folders",
              "The list only has alters, and everyone is in it. The button "
                  "with a folder above the list does the same",
              hidden,
              (on) => ms.foldersHidden = on,
            ),
            _switch(
              Icons.label,
              "Show as buttons above the list",
              "Otherwise they are in the list, as folders to open",
              !hidden && ms.groupsAsButtons,
              hidden ? null : (on) => ms.groupsAsButtons = on,
            ),
            _switch(
              Icons.visibility_off,
              "Only show alters in their folders",
              "Whoever is in a folder is only shown in there, or when you "
                  "search",
              folders && ms.hideGrouped,
              folders ? (on) => ms.hideGrouped = on : null,
            ),
            _switch(
              Icons.vertical_align_top,
              "Folders at the top",
              "Otherwise they are among the alters if you sort by name, and "
                  "below them if not",
              folders && ms.foldersFirst,
              folders ? (on) => ms.foldersFirst = on : null,
            ),
            _switch(
              Icons.sort_by_alpha,
              "Sort folders by name",
              "Otherwise they are in your own order",
              folders && ms.foldersByName,
              folders ? (on) => ms.foldersByName = on : null,
            ),
          ],
        ),
        Section(
          title: "Fronting",
          children: [
            _switch(
              Icons.person_pin,
              "Whoever is fronting at the top",
              "However the others are sorted",
              ms.frontingFirst,
              (on) => ms.frontingFirst = on,
            ),
            _switch(
              Icons.keyboard_double_arrow_up,
              "Also above the folders",
              "Otherwise they come right after the folders at the top",
              folders &&
                  ms.frontingFirst &&
                  (ms.frontingAboveFolders || !ms.foldersFirst),
              folders && ms.frontingFirst && ms.foldersFirst
                  ? (on) => ms.frontingAboveFolders = on
                  : null,
            ),
          ],
        ),
      ],
    );
  }
}
