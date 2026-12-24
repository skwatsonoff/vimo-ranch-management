/// VIMO's conversations, written down so that Claude or ChatGPT can see at the
/// next fix or update how the voice assistant really did: what the owner said,
/// what VIMO understood, did and answered, and what the owner had to put right
/// by hand. tools/voice_review reads them.
///
/// The words themselves are here on purpose; `voice_diagnostics.dart` never
/// has them. Kept only for people who agreed (voice_conversations.dart).
/// Sound is never kept. No Flutter in here, so the review tool can use it.
library;

import 'dart:async';
import 'dart:convert';

const conversationFormat = 'vimo.conversation.v1';

typedef Json = Map<String, Object?>;

/// Where conversations go: the owner's Firestore in the app, memory in tests.
abstract class JournalStore {
  Future<void> put(String id, Json conversation);
}

class MemoryJournalStore implements JournalStore {
  final Map<String, Json> visits = {};
  @override
  Future<void> put(String id, Json conversation) async =>
      visits[id] = Json.from(jsonDecode(jsonEncode(conversation)) as Map);
}

/// Writes down one visit to the voice screen. Nothing in here may ever slow
/// down or break the voice: every method is safe to call at any time.
class VoiceJournal {
  VoiceJournal({
    required this.store,
    bool Function()? keep,
    Object? Function(Object? value)? scrub,
    DateTime Function()? clock,
    this.saveAfter = const Duration(seconds: 4),
  }) : _keep = keep ?? (() => true),
       _scrub = scrub ?? ((v) => v),
       _clock = clock ?? DateTime.now;

  static const maxTurns = 240;

  final JournalStore? store;
  final bool Function() _keep;

  /// Takes out what must not be kept: people, phone numbers, money.
  final Object? Function(Object? value) _scrub;
  final Duration saveAfter;
  final DateTime Function() _clock;

  late final DateTime _begun = _clock();
  Json? _visit;
  final List<Json> _turns = [];
  Json? _turn;
  DateTime? _wordsAt;
  Timer? _timer;
  bool _waiting = false;

  String get id => '${_visit?['id'] ?? ''}';
  bool get hasWords => _turns.any((t) => t['owner'] != null);

  void begin(Json facts) {
    if (_visit != null) return;
    final stamp = _begun.toUtc().toIso8601String().replaceAll(RegExp(r'[-:]|\.\d+Z'), '');
    _visit = {
      'id': '${stamp}Z',
      'started': _local(_begun),
      ...facts,
    };
  }

  double get _seconds => (_clock().difference(_begun).inMilliseconds / 100).round() / 10;

  Json? _newTurn() {
    if (_visit == null || _turns.length >= maxTurns) return null;
    final turn = _turn = {'n': _turns.length + 1, 't': _seconds};
    _turns.add(turn);
    return turn;
  }

  /// A sentence for VIMO. [alternatives]: what else it could have been.
  void heard(
    String words, {
    List<String> alternatives = const [],
    bool typed = false,
    String? phase,
    int? firstWordsMs,
    int? wordsMs,
    bool? live,
  }) {
    final turn = _newTurn();
    if (turn == null) return;
    _wordsAt = _clock();
    turn.addAll({
      'owner': words,
      if (alternatives.isNotEmpty) 'could_be': alternatives.take(3).toList(),
      if (typed) 'typed': true,
      'phase': ?phase,
      'first_words_ms': ?firstWordsMs,
      'words_ms': ?wordsMs,
      'live': ?live,
    });
    _save();
  }

  /// It was not for VIMO (talk nearby while it slept): the words go.
  void notForVimo() {
    final turn = _turn;
    if (turn == null || turn['owner'] == null || turn.containsKey('vimo')) return;
    _turns.remove(turn);
    _turn = null;
    final visit = _visit!;
    visit['nearby_talk'] = ((visit['nearby_talk'] as int?) ?? 0) + 1;
    _save();
  }

  /// Something was said but no words came back.
  void missed(String why) {
    final turn = _newTurn();
    if (turn == null) return;
    _wordsAt = _clock();
    turn['missed'] = why;
    _save();
  }

  void understood(Json reading) => _add((turn) {
    final before = turn['understood'];
    turn['understood'] = {
      if (before is Map) ...before.cast<String, Object?>(),
      for (final e in reading.entries)
        if (e.value != null && e.value != '' && e.value != false) e.key: e.value,
    };
  });

  /// What VIMO did: `entry_added`, `entry_corrected`, `asked_cow`, …
  void did(String act, [Json details = const {}]) => _add((turn) {
    ((turn['did'] ??= <Object?>[]) as List).add({
      'act': act,
      for (final e in details.entries)
        if (e.value != null) e.key: e.value,
    });
  });

  /// VIMO's answer. Complete it with [spoken] when it is known how it went.
  Json? said(String text, String english) {
    if (_visit == null) return null;
    final turn = _turn ?? _newTurn();
    if (turn == null) return null;
    final line = <String, Object?>{'say': text, if (english != text) 'en': english};
    ((turn['vimo'] ??= <Object?>[]) as List).add(line);
    _save();
    return line;
  }

  /// The moment the sound of [line] began.
  void sounding(Json? line) {
    final at = _wordsAt;
    if (line == null || line.containsKey('after_ms') || at == null) return;
    line['after_ms'] = _clock().difference(at).inMilliseconds;
  }

  void spoken(Json? line, {required String outcome, String? by}) {
    if (line == null) return;
    line['voice'] = outcome;
    if (by != null) line['by'] = by;
    _save();
  }

  /// The owner put an entry right by hand on the report: the clearest sign
  /// that VIMO got it wrong.
  void fixedByHand(Json fix) {
    final visit = _visit;
    if (visit == null) return;
    ((visit['hand_fixes'] ??= <Object?>[]) as List).add(fix);
    _save();
  }

  /// `saved`, `left_as_draft`, …
  void result(Json how) {
    final visit = _visit;
    if (visit == null) return;
    visit['result'] = how;
    _save();
  }

  Json? get conversation {
    final visit = _visit;
    if (visit == null) return null;
    return {...visit, 'ended': _local(_clock()), 'turns': _turns};
  }

  /// Writes what is still waiting. A visit without a single sentence is not
  /// worth keeping.
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    final all = conversation, store = this.store;
    if (all == null || store == null || !_waiting) return;
    if (!hasWords && !_turns.any((t) => t.containsKey('missed'))) return;
    _waiting = false;
    try {
      if (_keep()) await store.put(id, _scrub(all) as Json);
    } catch (_) {/* Never in the way of the voice. */}
  }

  void _add(void Function(Json turn) change) {
    final turn = _turn ?? (_visit == null ? null : _newTurn());
    if (turn == null) return;
    change(turn);
    _save();
  }

  void _save() {
    if (_visit == null) return;
    _waiting = true;
    _timer ??= Timer(saveAfter, () {
      _timer = null;
      unawaited(flush());
    });
  }
}

String _local(DateTime t) {
  final off = t.timeZoneOffset;
  final sign = off.isNegative ? '-' : '+';
  String two(int n) => n.abs().toString().padLeft(2, '0');
  return '${t.toIso8601String().split('.').first}$sign${two(off.inHours)}:${two(off.inMinutes % 60)}';
}
