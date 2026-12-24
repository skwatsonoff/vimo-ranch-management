// Whole talks with VIMO on the real voice screen, as an owner speaks: what is
// said, and what VIMO must do. A sentence that went wrong in a real talk
// (tools/voice_review) is added here, with invented names, when it is fixed.
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/voice_journal.dart';

import '../tools/voice_review/review.dart';
import 'voice_talk.dart';

const ranch = <TestCow>[
  ('Kanmani', 'கண்மணி', {}), ('Lakshmi', 'லட்சுமி', {}), ('Maina', 'மைனா', {}),
  ('Meena', 'மீனா', {}), ('Sevalai', 'செவ்வாளை', {}), ('Karuppi', 'கருப்பி', {}),
  ('Vellachi', 'வெள்ளச்சி', {}), ('Ganga', 'கங்கா', {}),
];

/// The talks: each sentence with what VIMO does.
const talks = <String, List<(String?, String)>>{
  'wake, entries, corrections, questions': [
    ('ஹே விமோ', 'listening'),
    ('கண்மணி அஞ்சு லிட்டர்', 'entry_added Kanmani 5.0'),
    ('மைனா ஆறரை லிட்டர்', 'entry_added Maina 6.5'),
    ('இல்ல ஏழு லிட்டர்', 'entry_corrected Maina 7.0'),
    ('இல்ல மீனா', 'entry_corrected Meena 7.0'),
    ('மொத்தம் எவ்வளவு', 'answered 12.0'),
    ('கண்மணி எவ்வளவு குடுத்துச்சு', 'answered Kanmani 5.0'),
    ('கண்மணி எத்தனை லிட்டர்', 'answered Kanmani 5.0'),
    ('இன்னும் எந்த மாடு பாக்கி', 'answered'),
    ('முடிஞ்சது', 'opened_report'),
  ],
  'one thing at a time, fractions, undo': [
    ('ஹே விமோ கண்மணிக்கு அஞ்சு லிட்டர் போடு', 'entry_added Kanmani 5.0'),
    ('லட்சுமி', 'asked_litres Lakshmi'),
    ('ஹே விமோ', 'asked_litres Lakshmi'),
    ('நாலு லிட்டர்', 'entry_added Lakshmi 4.0'),
    ('கங்கா மூணே கால் லிட்டர்', 'entry_added Ganga 3.25'),
    ('மைனா இருபத்தஞ்சு லிட்டர்', 'entry_added Maina 25.0'),
    ('கடைசியா போட்டத எடுத்துடு', 'asked_undo Maina 25.0'),
    ('ஆமா', 'entry_removed Maina 25.0'),
  ],
  'no milk, twice the same cow, a wrong cow': [
    ('காலையில கண்மணி எட்டு லிட்டர் குடுத்துச்சு', 'entry_added Kanmani 8.0'),
    ('கருப்பி பால் கறக்கல', 'no_milk Karuppi'),
    ('மைனா', 'asked_litres Maina'),
    ('பால் குடுக்கல', 'no_milk Maina'),
    ('கண்மணி மூணு லிட்டர்', 'asked_confirm Kanmani 3.0'),
    ('சேர்த்துடு', 'entry_added Kanmani 3.0'),
    ('கண்மணி இல்ல லட்சுமி', 'entry_corrected Lakshmi 3.0'),
  ],
  'never guessed': [
    ('அஞ்சு லிட்டர்', 'asked_cow 5.0'),
    ('கருப்பி', 'asked_confirm Karuppi 5.0'),
    ('கருப்பி இல்ல', 'asked_cow 5.0'),
    ('வெள்ளச்சி', 'asked_confirm Vellachi 5.0'),
    ('சரி', 'entry_added Vellachi 5.0'),
    ('லட்சுமிக்கு அரை லிட்டர் கம்மியா அஞ்சு லிட்டர்', 'asked_litres Lakshmi'),
    ('வேணாம்', 'dropped'),
    ('மீனா', 'asked_litres Meena'),
    ('ராணி அஞ்சு லிட்டர்', 'asked_confirm Meena 5.0'),
    ('வேணாம்', 'dropped'),
    ('மைனா முப்பத்திரெண்டு லிட்டர்', 'asked_confirm Maina 32.0'),
    ('இல்ல இருபத்திரெண்டு', 'entry_added Maina 22.0'),
  ],
  'not milking': [
    ('முருகனுக்கு ரெண்டு லிட்டர் வித்தேன்', 'refused_sale'),
    ('ராணிக்கு அஞ்சு லிட்டர்', 'refused_sale'),
    ('நாளைக்கு மழை வருமா', 'not_understood'),
    (null, ''),
    ('கண்மணி ஐநூறு மில்லி', 'entry_added Kanmani 0.5'),
  ],
  'several cows in one breath': [
    (
      'கண்மணி 5 லிட்டர் லட்சுமி 6 லிட்டர் மைனா ஏழரை',
      'entry_added Kanmani 5.0, entry_added Lakshmi 6.0, entry_added Maina 7.5',
    ),
  ],
};

void main() {
  setUpAll(VoiceTalk.openBoxes);
  tearDownAll(VoiceTalk.done);

  // One test: Hive's boxes belong to the clock of the test that uses them.
  testWidgets('whole talks', (tester) async {
    for (final MapEntry(key: name, value: sentences) in talks.entries) {
      final talk = VoiceTalk(tester);
      await talk.begin(ranch);
      for (final (words, does) in sentences) {
        final turn = await talk.say(words);
        expect(VoiceTalk.did(turn).join(', '), does, reason: '$name: $words');
        if (does.endsWith(' 3.25') && does.startsWith('entry_added')) {
          expect(find.text('3.25 L'), findsOneWidget, reason: 'shown as it was said');
        }
        if (words != null) {
          expect(turn['owner'], words);
          expect(turn['words_ms'], isA<int>(), reason: 'how long the words took');
        }
        if (words == null) expect(turn['missed'], isNotNull);
        if (!name.startsWith('several')) {
          expect(VoiceTalk.answer(turn), isNotEmpty, reason: '$name: $words');
        }
      }
      await talk.close();

      // What Claude or ChatGPT gets of it.
      final kept = talk.record!;
      expect(kept['cows'], [for (final (cow, _, _) in ranch) cow]);
      // One more: VIMO's own greeting.
      expect(kept['turns'], hasLength(sentences.length + 1));
      final review = reviewOf([kept], now: DateTime(2027));
      expect(conversationsFrom(review).single, kept);
      expect(review, isNot(contains('was not heard')), reason: 'VIMO was audible');
    }

    // People, phone numbers and money are never kept.
    final talk = VoiceTalk(tester);
    await talk.begin(ranch);
    await talk.say('Tester 98765 43210 கிட்ட 500 ரூபாய் வாங்கு ஐநூறு ரூபா');
    await talk.close();
    final kept = '${talk.record}';
    expect(kept, isNot(contains('Tester')));
    expect(kept, isNot(contains('98765')));
    expect(kept, isNot(contains('500')));
    expect(kept, isNot(contains('ஐநூறு')));

    final silent = VoiceTalk(tester);
    await silent.begin(ranch);
    await silent.close();
    expect(silent.record, isNull, reason: 'nothing is kept without words');

    // A voice that made no sound is in the review.
    final mute = VoiceTalk(tester)..voiceWorks = false;
    await mute.begin(ranch);
    final turn = await mute.say('கண்மணி அஞ்சு லிட்டர்');
    await mute.close();
    expect(VoiceTalk.did(turn), ['entry_added Kanmani 5.0']);
    expect(checkConversation(mute.record!).map((c) => c.kind), contains('voice_silent'));
  });

  group('journal', () {
    test('talk nearby is not kept, only counted', () async {
      final store = MemoryJournalStore();
      final journal = VoiceJournal(store: store)..begin({'app': 'test'});
      journal
        ..heard('நம்ம வீட்டு விஷயம்')
        ..notForVimo()
        ..heard('ஹே விமோ')
        ..did('listening');
      await journal.flush();
      final kept = store.visits.values.single;
      expect('$kept', isNot(contains('விஷயம்')));
      expect(kept['nearby_talk'], 1);
      expect(kept['turns'], hasLength(1));
    });

    test('nothing is written for a person who said no', () async {
      final store = MemoryJournalStore();
      final journal = VoiceJournal(store: store, keep: () => false)..begin({});
      journal.heard('கண்மணி அஞ்சு லிட்டர்');
      await journal.flush();
      expect(store.visits, isEmpty);
    });
  });

  group('review', () {
    Json visit(List<Json> turns, [Json more = const {}]) => {
      'id': '20270101T060000Z', 'started': '2027-01-01T06:00:00+05:30',
      'cows': ['Kanmani', 'Maina'], 'turns': turns, ...more,
    };

    test('finds what went wrong', () {
      final kinds = {
        for (final c in checkConversation(visit([
          {
            'n': 1, 'owner': 'Kanmani 5 litre', 'first_words_ms': 2000, 'words_ms': 4000,
            'did': [{'act': 'entry_added', 'cow': 'Kanmani', 'litres': 5}],
            'vimo': [{'say': 'சேர்த்தேன்', 'voice': 'silent', 'after_ms': 3000}],
          },
          {'n': 2, 'owner': 'illa 6', 'did': [{'act': 'entry_corrected', 'cow': 'Kanmani', 'litres': 6}]},
          {'n': 3, 'did': [{'act': 'asked_cow'}]},
          {'n': 4, 'did': [{'act': 'asked_cow'}]},
          {'n': 5, 'did': [{'act': 'not_understood'}]},
          {'n': 6, 'missed': 'no answer'},
        ], {'hand_fixes': [{'cow': 'Maina', 'field': 'litres', 'from': 5, 'to': 7}]})))
          c.kind,
      };
      expect(kinds, {
        'voice_silent', 'slow_answer', 'slow_first_words', 'slow_words',
        'put_right_by_voice', 'asked_again', 'not_understood', 'missed', 'put_right_by_hand',
      });
    });

    test("compares with today's rules", () {
      final old = visit([
        {'n': 1, 'owner': 'Kanmani moone kaal litre', 'understood': {'intent': 'milk_record', 'cow': 'Kanmani', 'litres': .25}},
        {'n': 2, 'owner': 'Maina 5 litre', 'understood': {'intent': 'milk_record', 'cow': 'Maina', 'litres': 5}},
      ]);
      final changed = readDifferently(old);
      expect(changed.single, contains('Kanmani, 0.25 L, is now Kanmani, 3.25 L'));
      expect(reviewOf([old], now: DateTime(2027)), contains(changed.single));
    });

    test('a long history keeps its newest talks', () {
      final many = [
        for (var i = 0; i < 40; i++)
          {...visit([{'n': 1, 'owner': 'x' * 500}]), 'id': 'visit$i'},
      ];
      final review = reviewOf(many, now: DateTime(2027), maxLength: 5000);
      final kept = conversationsFrom(review);
      expect(kept.first['id'], 'visit39');
      expect(kept.length, lessThan(10));
      expect(review, contains('${40 - kept.length} older ones were left out'));
    });
  });
}
