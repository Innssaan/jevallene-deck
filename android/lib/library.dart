// Profiles: each has its own deck, and may name the PC programs that bring it up.
import 'dart:convert';

import 'deck.dart';

class Profile {
  Profile(this.id, this.name, this.deck, {List<String>? apps}) : apps = apps ?? [];

  final String id;
  String name;
  Deck deck;

  /// Executable names, lower case.
  List<String> apps;

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
      j['id'] as String, j['name'] as String, Deck.fromJson(j['deck'] as Map<String, dynamic>),
      apps: [for (final a in j['apps'] as List? ?? const []) a as String]);

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'apps': apps, 'deck': deck.toJson()};

  /// A copy that shares nothing with the original.
  Profile copy(String id, String name) =>
      Profile(id, name, Deck.fromJson(jsonDecode(jsonEncode(deck.toJson())) as Map<String, dynamic>));
}

class Library {
  Library(this.profiles, {String? active, this.auto = false}) : active = active ?? profiles.first.id;

  final List<Profile> profiles;
  String active;
  bool auto;

  Profile get current => profiles.firstWhere((p) => p.id == active, orElse: () => profiles.first);

  /// Reads the stored layout, including one saved before profiles existed.
  factory Library.fromJson(Map<String, dynamic>? j) {
    if (j == null) return Library([Profile('default', 'Utama', Deck.initial())]);
    if (j['profiles'] is! List) return Library([Profile('default', 'Utama', Deck.fromJson(j))]);
    final profiles = [for (final p in j['profiles'] as List) Profile.fromJson(p as Map<String, dynamic>)];
    if (profiles.isEmpty) return Library.fromJson(null);
    return Library(profiles, active: j['active'] as String?, auto: j['auto'] == true);
  }

  Map<String, dynamic> toJson() =>
      {'active': active, 'auto': auto, 'profiles': [for (final p in profiles) p.toJson()]};

  Profile? forApp(String app) => profiles.where((p) => p.apps.contains(app.toLowerCase())).firstOrNull;
}

/// Switches only when the focused program changes, so a profile picked by hand
/// stays until you move to another program.
class AutoSwitch {
  String _seen = '';

  /// Returns the profile that became active, or null if nothing changed.
  Profile? apply(Library library, String app) {
    if (app.isEmpty || app == _seen) return null;
    _seen = app;
    if (!library.auto) return null;
    final match = library.forApp(app);
    if (match == null || match.id == library.active) return null;
    library.active = match.id;
    return match;
  }
}
