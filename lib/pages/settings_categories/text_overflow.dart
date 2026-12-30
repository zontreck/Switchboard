import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/pages/elements.dart';
import 'package:switchboard/glass.dart';
import 'package:switchboard/theme.dart';

class TextOverflowSettings extends StatefulWidget {
  const TextOverflowSettings({super.key});

  @override
  State<StatefulWidget> createState() {
    return _txtover();
  }
}

class _txtover extends State<TextOverflowSettings> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Text overflow")),
      body: BesideCamera(
        child: Padding(
          padding: EdgeInsetsGeometry.all(16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.start,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Text("Alter Widgets", style: TextStyle(fontSize: 20)),
                ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Column(
                      children: [
                        SizedBox(height: 20),
                        AlterWidget(
                          name:
                              "This alter has a really, really, really, really long name!",
                        ),
                        SizedBox(height: 8),
                        Divider(),
                        SizedBox(height: 20),
                        Toggle(
                          box: true,
                          value: MemoryState.A.overflowDots,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadiusGeometry.circular(8),
                          ),
                          title: Text(
                            "Replace the cut off text with three dots (...)",
                          ),
                          secondary: Icon(Icons.more),
                          onChanged: (B) async {
                            if (B) {
                              MemoryState.A.overflowAnimate = false;
                              MemoryState.A.overflowDots = true;
                            } else {
                              MemoryState.A.overflowDots = false;
                              MemoryState.A.overflowAnimate = true;
                            }

                            setAppSettings();

                            setState(() {});
                          },
                        ),
                        Toggle(
                          box: true,
                          value: MemoryState.A.overflowAnimate,
                          onChanged: (B) async {
                            if (B) {
                              MemoryState.A.overflowAnimate = true;
                              MemoryState.A.overflowDots = false;
                            } else {
                              MemoryState.A.overflowDots = true;
                              MemoryState.A.overflowAnimate = false;
                            }

                            setAppSettings();

                            setState(() {});
                          },
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadiusGeometry.circular(8),
                          ),
                          title: Text("Side Scroll overflowing text"),
                          secondary: Icon(Icons.animation_sharp),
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
