import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:libacflutter/Constants.dart';
import 'package:switchboard/file_picker.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/pages/editAlter.dart';
import 'package:switchboard/theme.dart';

class FontPage extends StatefulWidget {
  /// Lets somebody choose a font file.
  final Future<Uint8List?> Function() choose;
  const FontPage({super.key, this.choose = FileLoader.font});

  @override
  State<StatefulWidget> createState() {
    return _fontPage();
  }
}

class _fontPage extends State<FontPage> {
  TextEditingController URLController = TextEditingController();

  bool _busy = false;

  @override
  void dispose() {
    URLController.dispose();
    super.dispose();
  }

  /// Uses the font that [get] brings, and offers to save it. Null changes
  /// nothing.
  Future<void> _use(Future<Uint8List?> Function() get) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final font = await get();
      if (font != null) {
        await setApplicationFont(font);
        if (mounted) await _offerToSave(font);
      }
    } on FormatException catch (e) {
      if (mounted) showMessage(context, e.message);
    } catch (_) {
      if (mounted) showMessage(context, "That font could not be loaded.");
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<Uint8List?> _download() async {
    final url = Uri.tryParse(URLController.text.trim());
    if (url == null || !url.isScheme("https") && !url.isScheme("http")) {
      throw const FormatException("Enter the web address of a font.");
    }
    final reply = await Dio().getUri<List<int>>(
      url,
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(reply.data!);
  }

  /// Offers to keep [font] in the library, under a name.
  Future<void> _offerToSave(Uint8List font) async {
    final name = await askText(
      context,
      title: "Name the font to keep it",
      button: "Save",
    );
    if (name == null || name.isEmpty) return;
    await saveFont(name, font);
    if (mounted) showMessage(context, "Saved");
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Font Changer")),
      body: BesideCamera(
        child: Padding(
          padding: EdgeInsetsGeometry.all(8),
          child: SingleChildScrollView(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.start,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(height: 25),
                Center(
                  child: Text("Font Selection", style: TextStyle(fontSize: 22)),
                ),
                Divider(),
                Card(
                  elevation: 8,
                  child: Padding(
                    padding: EdgeInsetsGeometry.all(8),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.start,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ListTile(
                          title: Text(
                            "This feature is currently experimental, and may change over time with very little warning.",
                          ),
                        ),
                        SizedBox(height: 8),
                        Divider(),
                        ListTile(
                          title: Text("Select Font"),
                          subtitle: Text(
                            "Select a downloaded font and import it into your app.",
                          ),
                          leading: Icon(Icons.font_download),
                          trailing: Icon(Icons.arrow_outward),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadiusGeometry.circular(16),
                          ),
                          onTap: () => _use(widget.choose),
                        ),

                        Divider(),

                        ListTile(
                          title: Text("Font Library"),
                          subtitle: Text(
                            "Browse and select a font from ones you have already imported.",
                          ),
                          leading: Icon(Icons.library_books),
                          trailing: Icon(Icons.forward),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadiusGeometry.circular(8),
                          ),
                          onTap: () {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text("This feature is coming soon!"),
                              ),
                            );
                          },
                        ),
                        Divider(),

                        SizedBox(height: 16),
                        TextField(
                          controller: URLController,
                          decoration: InputDecoration(
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            hintText: "https://example.com/font.ttf",
                          ),
                        ),
                        SizedBox(height: 8),
                        ListTile(
                          title: Text("Load Font From URL"),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadiusGeometry.circular(32),
                          ),
                          subtitle: Text(
                            "Download the font and use it from direct URL.",
                          ),
                          leading: Icon(Icons.download),
                          tileColor: Color.fromARGB(75, 10, 10, 10),
                          onTap: () => _use(_download),
                        ),
                      ],
                    ),
                  ),
                ),

                SizedBox(height: 25),
                Center(
                  child: Text(
                    "Danger",
                    style: TextStyle(fontSize: 20, color: Colors.red),
                  ),
                ),
                Card(
                  elevation: 8,
                  child: Padding(
                    padding: EdgeInsetsGeometry.all(8),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.start,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(height: 8),
                        ListTile(
                          title: Text("Clear Custom Font"),
                          subtitle: Text(
                            "Clears the current font and resets it back to the default. (Does not erase Font Library)",
                          ),
                          leading: Icon(Icons.delete),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadiusGeometry.circular(8),
                          ),
                          tileColor: LibACFlutterConstants.TITLEBAR_COLOR,
                          onTap: () async {
                            await clearApplicationFont();
                            setState(() {});
                          },
                        ),
                        SizedBox(height: 8),
                        ListTile(
                          title: Text("Clear Font Library"),
                          subtitle: Text(
                            "Delete all saved fonts in the Font Library",
                          ),
                          leading: Icon(Icons.delete_forever),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadiusGeometry.circular(8),
                          ),
                          tileColor: LibACFlutterConstants.TITLEBAR_COLOR,
                          onTap: () async {
                            await showDialog(
                              context: context,
                              builder: (bldr) {
                                return CupertinoAlertDialog(
                                  title: Text("Are you sure?"),
                                  content: Text(
                                    "This action is irreversible",
                                    style: TextStyle(fontSize: 20),
                                  ),
                                  actions: [
                                    CupertinoDialogAction(
                                      isDestructiveAction: true,
                                      onPressed: () async {
                                        await setFontJson({});
                                        setState(() {});
                                        Navigator.pop(context);
                                      },
                                      child: Text("Yes"),
                                    ),
                                    CupertinoDialogAction(
                                      isDefaultAction: true,
                                      isDestructiveAction: false,
                                      child: Text("Cancel"),
                                      onPressed: () {
                                        Navigator.pop(context);
                                      },
                                    ),
                                  ],
                                );
                              },
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
