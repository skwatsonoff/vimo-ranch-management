part of 'main.dart';

// =============================================================================
//  Keeping what is said to VIMO, so that Claude or ChatGPT can check at the
//  next fix whether VIMO heard, understood and did the right thing. Nobody has
//  to look at it or send it: tools/voice_review fetches it.
//
//  * Only for people who said yes (asked once; off in Settings > VIMO Voice).
//  * Written words only, no sound, and without people's names, phone numbers
//    and money. In Firestore, where only the person and the review can read
//    it. Gone after [_talksKeptFor], or at once with "Delete my data".
// =============================================================================

const _keepTalks = 'keepVoiceTalks';
const _talksKeptFor = Duration(days: 180);

/// Yes, no, or null while this person has not been asked.
bool? _talksChoice() {
  final v = settingValue(accountSetting(_keepTalks), null);
  return v is bool ? v : null;
}

/// Tests have nobody signed in.
@visibleForTesting
JournalStore? debugJournalStore;

VoiceJournal _newJournal() {
  final uid = signedInUid;
  final store = debugJournalStore ?? (uid.isEmpty ? null : _TalkStore(uid));
  return VoiceJournal(
    store: store,
    keep: () => debugJournalStore != null || (signedInUid == uid && _talksChoice() == true),
    scrub: (v) => ReportScrubber(hideNames: true, people: _peopleNotToName()).value(v),
  );
}

/// Everybody who must not be named. A cow with a person's name keeps it:
/// without the cow nobody can judge an entry.
Set<String> _peopleNotToName() {
  final cows = {for (final c in cowNames()) c.trim().toLowerCase()};
  return {
    currentUserName(),
    for (final box in const ['family_users', 'ranch_customers', 'vendor_people'])
      if (Hive.isBoxOpen(box))
        for (final row in Hive.box(box).values)
          if (row is Map) txt(asMap(row), 'name'),
  }.where((n) => n.trim().isNotEmpty && !cows.contains(n.trim().toLowerCase())).toSet();
}

/// voice_conversations/{uid}/visits/{id}. Firestore keeps a write made
/// without internet and sends it later by itself.
class _TalkStore implements JournalStore {
  _TalkStore(String uid)
    : _visits = FirebaseFirestore.instance
          .collection('voice_conversations').doc(uid).collection('visits');
  final CollectionReference<Map<String, dynamic>> _visits;
  bool _tidied = false;

  @override
  Future<void> put(String id, Json conversation) async {
    await _visits.doc(id).set({
      'json': jsonEncode(conversation),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    if (_tidied) return;
    _tidied = true;
    final before = Timestamp.fromDate(DateTime.now().subtract(_talksKeptFor));
    await _delete(_visits.where('updatedAt', isLessThan: before).limit(50));
  }

  Future<void> clear() async {
    while (await _delete(_visits.limit(50)) == 50) {}
  }

  static Future<int> _delete(Query<Map<String, dynamic>> query) async {
    final old = await query.get();
    await Future.wait([for (final d in old.docs) d.reference.delete()]);
    return old.docs.length;
  }
}

/// Deletes this person's kept talks and keeps no more until they say so.
Future<void> deleteMyTalks() async {
  if (signedInUid.isEmpty) return;
  await setSetting(accountSetting(_keepTalks), false);
  await _TalkStore(signedInUid).clear();
}

/// Asks once whether VIMO may keep the talks. The VIMO Team asked for this
/// itself and is not asked. [free]: nothing is going on that a question
/// would disturb.
Future<void> settleTalksChoice(BuildContext context, bool Function() free) async {
  final uid = signedInUid;
  if (uid.isEmpty || !canRecordEntries || _talksChoice() != null) return;
  final team = await VimoTeam.isMember();
  if (signedInUid != uid || _talksChoice() != null) return;
  if (team) return setSetting(accountSetting(_keepTalks), true);
  // Not known yet (no internet): ask another time.
  if (VimoTeam._memberUid != uid || !context.mounted || !free()) return;
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(bi('Help VIMO get better?', 'VIMO இன்னும் நன்றாகப் புரிந்துகொள்ள உதவலாமா?')),
      content: Text(_talksExplained()),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(bi('No', 'வேண்டாம்'))),
        TextButton(onPressed: () => Navigator.pop(context, true), child: Text(bi('Yes', 'சரி'))),
      ],
    ),
  );
  if (yes != null && signedInUid == uid) await setSetting(accountSetting(_keepTalks), yes);
}

String _talksExplained() => bi(
  'What you say to VIMO and its answers are kept as text. The people who make VIMO and their AI helpers (Claude, ChatGPT) read it to find and fix mistakes. No sound; names of people, phone numbers and money are taken out. Deleted after ${_talksKeptFor.inDays} days. You can turn it off any time in Settings.',
  'நீங்கள் VIMO-விடம் சொல்வதும் அதன் பதிலும் எழுத்தாகச் சேமிக்கப்படும். தவறுகளைக் கண்டுபிடித்துச் சரிசெய்ய, VIMO-வை உருவாக்குபவர்களும் அவர்களின் AI உதவியாளர்களும் (Claude, ChatGPT) அதைப் படிப்பார்கள். ஒலி சேராது; ஆட்களின் பெயர், phone எண், பணம் நீக்கப்படும். ${_talksKeptFor.inDays} நாட்களில் அழிந்துவிடும். அமைப்புகளில் எப்போது வேண்டுமானாலும் நிறுத்தலாம்.',
);
