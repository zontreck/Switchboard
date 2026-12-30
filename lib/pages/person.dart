import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/dart/atlantis.dart';

/// Somebody's profile picture in Atlantis, or the first letter of their name.
class PersonImage extends StatelessWidget {
  final String name;

  /// Null for none.
  final String? address;
  final double size;
  const PersonImage({
    super.key,
    required this.name,
    required this.address,
    this.size = 40,
  });

  /// That of any account, by its ID.
  PersonImage.of(
    String account, {
    super.key,
    required this.name,
    this.size = 40,
  }) : address = Atlantis.pictureOf(account);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final letter = ColoredBox(
      color: colors.primaryContainer,
      child: Center(
        child: ExcludeSemantics(
          child: Text(
            name.isEmpty ? "?" : name.characters.first.toUpperCase(),
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              color: colors.onPrimaryContainer,
              fontSize: size * .45,
              height: 1,
            ),
          ),
        ),
      ),
    );
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return SizedBox.square(
      dimension: size,
      child: ClipOval(
        child: address == null
            ? letter
            : Image.network(
                address!,
                fit: BoxFit.cover,
                cacheWidth: pixels,
                excludeFromSemantics: true,
                // The letter, until it is there.
                frameBuilder: (_, image, frame, _) =>
                    frame == null ? letter : image,
                errorBuilder: (_, _, _) => letter,
              ),
      ),
    );
  }
}

/// That of whoever is signed in, which changes along with it.
class OwnImage extends StatelessWidget {
  final double size;
  const OwnImage({super.key, this.size = 40});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Atlantis.A.picture,
    builder: (_, address, _) => PersonImage(
      name: MemoryState.A.currentUser.Name,
      address: address,
      size: size,
    ),
  );
}
