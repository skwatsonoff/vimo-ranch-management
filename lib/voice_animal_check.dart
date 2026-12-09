/// What VIMO says when the spoken name is not a cow it can record milk for.
///
/// Milk is recorded only for active female cows. A name can still belong to
/// the ranch: a calf, a bull, or a cow that was sold or died. Or it may only
/// sound like one of the milking cows. Each case gets its own answer instead
/// of a bare "Which cow?".
library;

import 'voice_parser.dart';

enum SpokenAnimalKind {
  /// Sounds like one (or a few) of the milking cows: ask "Lakshmi?".
  similarCow,

  /// A calf of this ranch: no milk entry for it.
  calf,

  /// A male animal: no milk entry.
  bull,

  /// Sold or died: no longer on the ranch.
  gone,

  /// Clearly a name, but no animal of this ranch is called that.
  unknown,
}

/// One animal of the ranch, as far as names are concerned.
class RanchAnimalName {
  final String name;

  /// 'cow' or 'calf'.
  final String type;
  final bool male;

  /// 'Active', 'Sold', 'Died'...
  final String status;
  const RanchAnimalName(this.name, {required this.type, this.male = false, this.status = 'Active'});
}

class SpokenAnimal {
  final SpokenAnimalKind kind;

  /// The animal it matched (for [SpokenAnimalKind.similarCow], the cow).
  final String? name;

  /// For [SpokenAnimalKind.similarCow]: every milking cow it sounds like.
  final List<String> choices;

  /// The words that seemed to name an animal, as heard.
  final String? heard;

  /// 'Sold', 'Died'... for [SpokenAnimalKind.gone].
  final String? status;

  const SpokenAnimal(this.kind, {this.name, this.choices = const [], this.heard, this.status});

  @override
  String toString() => 'SpokenAnimal(${kind.name}, $name, $heard)';
}

/// Looks at a sentence whose cow was not found among [milkCows].
///
/// [cowWords] are the words Gemini (or the owner's one-word answer) gave as
/// the name. Returns null when nothing in the sentence looks like a name, so
/// VIMO simply asks which cow.
SpokenAnimal? checkSpokenAnimal({
  required String text,
  String? cowWords,
  required List<String> milkCows,
  required List<RanchAnimalName> animals,
}) {
  final words = cowWords?.trim() ?? '';
  final source = words.isNotEmpty ? words : text.trim();
  if (source.isEmpty) return null;
  final heard = words.isNotEmpty ? words : null;

  // 1. Another animal of this ranch, clearly named: say why no milk.
  final milking = {for (final c in milkCows) c.toLowerCase()};
  final others = [
    for (final a in animals)
      if (a.name.trim().isNotEmpty && !milking.contains(a.name.trim().toLowerCase())) a,
  ];
  if (others.isNotEmpty) {
    final byName = {for (final a in others) a.name.trim(): a};
    final match = parseVoiceCommand(source, byName.keys.toList());
    final best = match.cow;
    if (best != null && match.cowIsSure) {
      // A sure match must also beat the closest milking cow.
      final rival = milkCows.isEmpty ? null : parseVoiceCommand(source, milkCows).cow;
      if (rival == null || rival.score < best.score) {
        final a = byName[best.name]!;
        final kind = a.status != 'Active'
            ? SpokenAnimalKind.gone
            : a.type == 'calf'
            ? SpokenAnimalKind.calf
            : a.male
            ? SpokenAnimalKind.bull
            : null;
        if (kind != null) {
          return SpokenAnimal(kind, name: a.name, heard: heard, status: a.status);
        }
      }
    }
  }

  // 2. Sounds like a milking cow, but not surely: ask which one was meant.
  if (milkCows.isNotEmpty) {
    final match = parseVoiceCommand(source, milkCows);
    final best = match.cow;
    if (best != null && best.score >= cowMaybeScore) {
      final close = match.closeCows;
      return SpokenAnimal(
        SpokenAnimalKind.similarCow,
        name: best.name,
        choices: close.length > 1 ? close : [best.name],
        heard: heard,
      );
    }
  }

  // 3. A name nobody here has. Only when the words were given as a name.
  if (heard != null && !RegExp(r'\d').hasMatch(heard) && heard.length <= 40) {
    return SpokenAnimal(SpokenAnimalKind.unknown, heard: heard);
  }
  return null;
}
