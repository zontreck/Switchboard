import 'dart:convert';
import 'dart:ui';

/// The people in the pictures for the stores. All of them are made up.
class Person {
  final String name, pronouns, about;
  final Color color;

  /// Draws them on a square from 0 to 100, over their color.
  final void Function(Canvas c) paint;
  final Map<String, Object> more;
  const Person(
    this.name,
    this.pronouns,
    this.color,
    this.about,
    this.paint, [
    this.more = const {},
  ]);
}

Paint _p(int color) => Paint()..color = Color(color);

/// Shoulders, neck and head. [behind] and [over] draw the hair.
void _portrait(
  Canvas c, {
  required int skin,
  required int shirt,
  void Function()? behind,
  void Function()? over,
}) {
  behind?.call();
  c.drawRRect(
    RRect.fromLTRBR(18, 76, 82, 130, const Radius.circular(24)),
    _p(shirt),
  );
  c.drawRRect(
    RRect.fromLTRBR(42, 58, 58, 84, const Radius.circular(8)),
    _p(skin),
  );
  c.drawOval(const Rect.fromLTRB(32, 26, 68, 70), _p(skin));
  over?.call();
}

final people = [
  Person(
    "Juniper",
    "she/her",
    const Color(0xFF2F6B52),
    "Keeps the plants alive and the kettle on. Always up for a **long "
        "walk**, and labels every jar in the kitchen.",
    (c) => _portrait(
      c,
      skin: 0xFFE3B08E,
      shirt: 0xFFF2D7A0,
      behind: () => c.drawRRect(
        RRect.fromLTRBR(24, 16, 76, 88, const Radius.circular(26)),
        _p(0xFF7A2F2A),
      ),
      over: () => c.drawPath(
        Path()
          ..moveTo(31, 50)
          ..cubicTo(29, 14, 72, 12, 69, 50)
          ..cubicTo(64, 34, 48, 34, 42, 32)
          ..cubicTo(40, 40, 34, 40, 31, 50),
        _p(0xFF8E3A33),
      ),
    ),
    {"Favorite drink": "Mint tea", "Plays an instrument": true},
  ),
  Person(
    "Wren",
    "they/them",
    const Color(0xFF6A58B8),
    "Draws maps of places that don't exist yet.",
    (c) => _portrait(
      c,
      skin: 0xFF8A5A44,
      shirt: 0xFF2B2452,
      over: () {
        for (final (x, y, r) in const [
          (34.0, 34.0, 10.0), (43.0, 26.0, 11.0), (55.0, 25.0, 11.0), //
          (65.0, 33.0, 10.0), (30.0, 44.0, 7.0), (70.0, 44.0, 7.0),
        ]) {
          c.drawCircle(Offset(x, y), r, _p(0xFF1E1633));
        }
      },
    ),
    {"Favorite drink": "Black coffee"},
  ),
  Person(
    "Atlas",
    "he/him",
    const Color(0xFF3F6E9E),
    "Knows the way, or finds one.",
    (c) {
      c.drawCircle(const Offset(68, 30), 11, _p(0xFFF7E3B0));
      c.drawPath(
        Path()..addPolygon(const [
          Offset(-5, 100), Offset(34, 38), Offset(74, 100), //
        ], true),
        _p(0xFF1F3B5C),
      );
      c.drawPath(
        Path()..addPolygon(const [
          Offset(34, 38), Offset(23.5, 54.5), Offset(31, 51), //
          Offset(36, 57), Offset(44.5, 54.5),
        ], true),
        _p(0xFFF3F6FA),
      );
      c.drawPath(
        Path()..addPolygon(const [
          Offset(38, 100), Offset(72, 56), Offset(108, 100), //
        ], true),
        _p(0xFF2C5480),
      );
    },
  ),
  Person(
    "Sable",
    "she/they",
    const Color(0xFF8C4A63),
    "Quiet until midnight.",
    (c) {
      c.drawCircle(const Offset(50, 48), 34, _p(0xFFF0C9A8));
      c.drawPath(
        Path()
          ..moveTo(24, 100)
          ..cubicTo(24, 74, 34, 70, 33, 58)
          ..lineTo(32, 32)
          ..lineTo(43, 42)
          ..lineTo(57, 42)
          ..lineTo(68, 32)
          ..lineTo(67, 58)
          ..cubicTo(66, 70, 76, 74, 76, 100)
          ..close(),
        _p(0xFF241A2B),
      );
      for (final x in const [43.0, 57.0]) {
        c.drawOval(
          Rect.fromCenter(center: Offset(x, 54), width: 6, height: 7),
          _p(0xFFF2C14E),
        );
      }
    },
    {"Favorite drink": "Cocoa"},
  ),
  Person(
    "Marigold",
    "she/her",
    const Color(0xFFC9772E),
    "Cooks for everyone, twice.",
    (c) {
      for (var ring = 0; ring < 2; ring++) {
        for (var i = 0; i < 10; i++) {
          c.save();
          c.translate(50, 50);
          c.rotate((i + ring * .5) * 0.6283);
          c.drawOval(
            Rect.fromCenter(
              center: Offset(0, ring == 0 ? -25 : -17),
              width: 17,
              height: ring == 0 ? 28 : 20,
            ),
            _p(ring == 0 ? 0xFFFFD36B : 0xFFFFB03A),
          );
          c.restore();
        }
      }
      c.drawCircle(const Offset(50, 50), 11, _p(0xFF7A3A12));
    },
  ),
  Person(
    "Echo",
    "it/its",
    const Color(0xFF3A7D84),
    "Has a song for that.",
    (c) => _portrait(
      c,
      skin: 0xFFF0CDB4,
      shirt: 0xFF17343A,
      behind: () =>
          c.drawOval(const Rect.fromLTRB(28, 16, 72, 62), _p(0xFFE9EDF2)),
      over: () {
        c.drawPath(
          Path()
            ..moveTo(31, 46)
            ..cubicTo(30, 14, 70, 14, 69, 46)
            ..lineTo(58, 34)
            ..lineTo(52, 40)
            ..lineTo(44, 33)
            ..close(),
          _p(0xFFE9EDF2),
        );
        c.drawArc(
          const Rect.fromLTRB(27, 14, 73, 70),
          3.3,
          2.83,
          false,
          _p(0xFF17343A)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5,
        );
        for (final x in const [28.0, 72.0]) {
          c.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(center: Offset(x, 48), width: 11, height: 19),
              const Radius.circular(5),
            ),
            _p(0xFFF2A65A),
          );
        }
      },
    ),
  ),
  Person("Lark", "he/they", const Color(0xFF4A5A8C), "First one up.", (c) {
    c.drawRect(const Rect.fromLTRB(0, 64, 100, 100), _p(0xFF2B3763));
    c.drawArc(
      const Rect.fromLTRB(26, 40, 74, 88),
      3.1416,
      3.1416,
      true,
      _p(0xFFF7A072),
    );
    for (var i = 0; i < 7; i++) {
      c.save();
      c.translate(50, 64);
      c.rotate((i - 3) * .48);
      c.drawRRect(
        RRect.fromLTRBR(-2.2, -44, 2.2, -31, const Radius.circular(2)),
        _p(0xFFF9C784),
      );
      c.restore();
    }
    for (final (y, w) in const [(73.0, 36.0), (81.0, 24.0), (89.0, 12.0)]) {
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(50, y), width: w, height: 3.4),
          const Radius.circular(2),
        ),
        _p(0xFFF7A072),
      );
    }
  }),
  Person(
    "Pip",
    "any pronouns",
    const Color(0xFF5E7F3B),
    "Collects round stones.",
    (c) {
      c.drawRRect(
        RRect.fromLTRBR(39, 48, 61, 88, const Radius.circular(10)),
        _p(0xFFF6E7CF),
      );
      c.drawPath(
        Path()
          ..moveTo(17, 56)
          ..cubicTo(17, 10, 83, 10, 83, 56)
          ..cubicTo(66, 63, 34, 63, 17, 56),
        _p(0xFFD0483E),
      );
      for (final (x, y, r) in const [
        (36.0, 40.0, 6.0),
        (56.0, 32.0, 5.0),
        (68.0, 46.0, 5.5),
        (50.0, 50.0, 4.0), //
      ]) {
        c.drawCircle(Offset(x, y), r, _p(0xFFFDF4E6));
      }
    },
  ),
];

String _uuid(int n) => "00000000-0000-4000-8000-${"$n".padLeft(12, "0")}";
String personId(String name) =>
    _uuid(100 + people.indexWhere((p) => p.name == name));

/// The folders and tags, and who is in them.
const _folders = [
  ("Garden house", 0xFF6FBF8B, null, ["Juniper", "Wren", "Marigold"]),
  ("Greenhouse", 0xFFA5C46B, 0, ["Pip"]),
  ("Night shift", 0xFF8C8CF0, null, ["Sable", "Echo"]),
  ("Workshop", 0xFFE0A35C, null, ["Atlas"]),
];
const _tags = [
  ("Cooks", 0xFFE58A5B, ["Marigold", "Juniper"]),
  ("Early birds", 0xFFF2C14E, ["Lark", "Juniper"]),
  ("Artists", 0xFFD97BA6, ["Wren", "Echo"]),
];

const _fields = [
  ("About", -1),
  ("Color", -2),
  ("Pronouns", -3),
  ("Favorite drink", 0),
  ("Birthday", 3),
  ("Plays an instrument", 5),
];

/// What the server would answer, by path. [images] is where avatars are.
Map<String, Object> exampleAnswers(String images, DateTime now) {
  final user = _uuid(1);
  List<int> argb(Color c) => [
    255,
    for (final v in [c.r, c.g, c.b]) (v * 255).round(),
  ];
  final fields = [
    for (final (i, (name, type)) in _fields.indexed)
      {"id": _uuid(10 + i), "name": name, "type": type, "order": i},
  ];
  Object field(int i, int kind, Object data) => {
    "id": _uuid(10 + i),
    "value": {"type": kind, "data": data},
  };
  String hex(int c) => c.toRadixString(16).toUpperCase();
  int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch ~/ 1000;
  Object front(int n, String name, Duration start, [Duration? end]) => {
    "id": _uuid(500 + n),
    "alter": personId(name),
    "start": ago(start),
    "end": end == null ? 0 : ago(end),
  };
  final current = [
    front(0, "Juniper", const Duration(hours: 2, minutes: 14)),
    front(1, "Echo", const Duration(minutes: 37)),
  ];
  Object answer(String path, Object data) => {
    "success": true,
    "path": path.split("?").first,
    "type": "GET",
    "id": _uuid(2),
    "reason": "",
    "data": data,
  };
  final all = {
    "/user": {
      "user": "river",
      "displayName": "river",
      "alter_count": people.length,
      "level": 1,
      "id": user,
      "fields": fields,
    },
    "/fields": fields,
    "/alters": {
      "count": people.length,
      "total": people.length,
      "done": true,
      "alters": [
        for (final (i, p) in people.indexed)
          {
            "id": personId(p.name),
            "user": user,
            "name": p.name,
            "avatar_url": "$images/avatar/$i",
            "banner_url": "$images/banner/$i",
            "order": i,
            "subid": 0,
            "parent": "00000000-0000-0000-0000-000000000000",
            "flags": 0,
            "proxy_name": "",
            "proxies": <String>[],
            "fields": base64.encode(
              utf8.encode(
                json.encode({
                  "A": [
                    field(0, 0, p.about),
                    field(1, 1, argb(p.color)),
                    field(2, 0, p.pronouns),
                    if (p.more["Favorite drink"] case final v?) field(3, 0, v),
                    if (p.more["Plays an instrument"] case final v?)
                      field(5, 0, v),
                  ],
                }),
              ),
            ),
          },
      ],
    },
    "/fronting?history=false": current,
    "/fronting?history=true": [
      ...current,
      front(
        2,
        "Lark",
        const Duration(hours: 5, minutes: 40),
        const Duration(hours: 2, minutes: 14),
      ),
      front(
        3,
        "Marigold",
        const Duration(hours: 19),
        const Duration(hours: 16, minutes: 20),
      ),
      front(
        4,
        "Sable",
        const Duration(hours: 15, minutes: 50),
        const Duration(hours: 12, minutes: 5),
      ),
      front(5, "Wren", const Duration(hours: 25), const Duration(hours: 19)),
      front(
        6,
        "Atlas",
        const Duration(hours: 43),
        const Duration(hours: 38, minutes: 30),
      ),
      front(7, "Pip", const Duration(hours: 46), const Duration(hours: 43)),
      front(8, "Juniper", const Duration(hours: 50), const Duration(hours: 46)),
    ],
    "/organize": {
      "folders": [
        for (final (i, (name, color, parent, inside)) in _folders.indexed)
          {
            "id": _uuid(200 + i),
            "name": name,
            "color": hex(color),
            "order": i,
            "parent": parent == null ? null : _uuid(200 + parent),
            "desc": "",
            "alters": inside.map(personId).toList(),
          },
      ],
      "tags": [
        for (final (i, (name, color, inside)) in _tags.indexed)
          {
            "id": _uuid(300 + i),
            "name": name,
            "color": hex(color),
            "order": i,
            "alters": inside.map(personId).toList(),
          },
      ],
    },
  };
  return {
    for (final MapEntry(:key, :value) in all.entries) key: answer(key, value),
  };
}

/// How the CDN lists somebody's images.
Map<String, Object> exampleImages({required bool avatars}) => {
  "files": [
    for (var i = 0; i < (avatars ? people.length : 23); i++)
      {
        "name": _uuid(600 + i),
        "size_bytes": 184000,
        "updated_at": "2026-12-01T12:00:00Z",
      },
  ],
};
