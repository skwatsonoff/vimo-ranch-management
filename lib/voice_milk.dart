part of 'main.dart';

// =============================================================================
//  Voice milk mode.
//
//  The phone sits in a shirt pocket during milking. VIMO listens for its
//  wake word ("Vimo" / "Hey Vimo"), answers "ம்ம்?", and takes sentences like
//  "மைனா 5 லிட்டர்" or "Maina add 5 litre" in any mix of Tamil, English and
//  Hindi. A clear sentence is added at once and read back; anything unclear
//  (which cow, how many litres, a name that only sounds close) is asked like
//  a person would ask. "முடிஞ்சது" / "finish" ends the session with an
//  editable report, and nothing reaches the milk records until Save.
//
//  The understanding itself lives in voice_parser.dart and is unit tested.
// =============================================================================

/// One milk entry heard during a voice session (not yet saved).
class VoiceMilkEntry {
  final String id;
  String cow;
  double litres;
  DateTime at;
  final String heard;

  /// "Morning" or "Evening" when it was said; otherwise taken from [at].
  String? sessionOverride;
  final bool requiresSessionConfirmation;

  VoiceMilkEntry({
    required this.id,
    required this.cow,
    required this.litres,
    required this.at,
    required this.heard,
    String? session,
    this.requiresSessionConfirmation = false,
  }) : sessionOverride = session;

  String get session => sessionOverride ?? milkSessionForTime(at);

  Map<String, dynamic> toMap() => {
    'id': id,
    'cow': cow,
    'litres': litres,
    'at': at.toIso8601String(),
    // What was heard stays in memory only: the draft on the phone keeps
    // the entry itself, never the words.
    if (sessionOverride != null) 'session': sessionOverride,
    if (requiresSessionConfirmation && sessionOverride == null)
      'confirmSession': true,
  };

  static VoiceMilkEntry? fromMap(dynamic raw) {
    final m = asMap(raw);
    final at = DateTime.tryParse(txt(m, 'at'));
    if (at == null || txt(m, 'cow').isEmpty) return null;
    return VoiceMilkEntry(
      id: txt(m, 'id', at.microsecondsSinceEpoch.toString()),
      cow: txt(m, 'cow'),
      litres: numv(m, 'litres'),
      at: at,
      heard: txt(m, 'heard'),
      session: txt(m, 'session').isEmpty ? null : txt(m, 'session'),
      requiresSessionConfirmation: m['confirmSession'] == true,
    );
  }
}

/// Choose from installed Tamil voices only. Web Speech often omits gender;
/// never infer it from pitch. A user's explicit choice always wins.
Map<String, String>? preferredTamilVoice(List<dynamic> voices, String choice) {
  Map<String, String>? best;
  var bestScore = -1000;
  for (final v in voices.whereType<Map>()) {
    final name = '${v['name'] ?? ''}'.trim();
    final locale = '${v['locale'] ?? ''}';
    final tag = locale.toLowerCase().replaceAll('_', '-');
    if (name.isEmpty || (tag != 'ta' && !tag.startsWith('ta-'))) continue;
    final gender = '${v['gender']}'.toLowerCase();
    final label = '$name ${v['identifier']} ${v['quality']}'.toLowerCase();
    final female = gender == 'female' ||
        RegExp(r'\b(female|vani|pallavi|shruti|shruthi|shobana|வாணி)\b').hasMatch(label);
    final score = (name == choice ? 500 : 0) +
        (female ? 120 : gender == 'male' ? -120 : 0) +
        (tag == 'ta-in' ? 45 : 0) +
        (RegExp('premium|neural|natural').hasMatch(label) ? 30 :
            label.contains('enhanced') ? 20 : 0) +
        (v['network_required'] == true ? -20 : 0);
    if (score > bestScore) {
      bestScore = score;
      best = {'name': name, 'locale': locale};
    }
  }
  return best;
}

/// A recognition language VIMO can listen in.
class VoiceLocale {
  final String id, label, short;
  const VoiceLocale(this.id, this.label, this.short);
}

const voiceLocales = <VoiceLocale>[
  VoiceLocale('ta-IN', 'தமிழ் + English', 'தமிழ்'),
  VoiceLocale('en-IN', 'English (India)', 'EN'),
  VoiceLocale('hi-IN', 'हिन्दी', 'हि'),
  VoiceLocale('te-IN', 'తెలుగు', 'తె'),
  VoiceLocale('kn-IN', 'ಕನ್ನಡ', 'ಕ'),
  VoiceLocale('ml-IN', 'മലയാളം', 'മ'),
];

const _voiceDraftKey = 'voiceMilkDraft';
const _voiceLocaleKey = 'voiceMilkLocale';

String _defaultVoiceLocale() {
  final saved = settingText(_voiceLocaleKey, '');
  if (voiceLocales.any((l) => l.id == saved)) return saved;
  return switch (appLanguage.code) {
    'ta' => 'ta-IN',
    'hi' => 'hi-IN',
    'te' => 'te-IN',
    'kn' => 'kn-IN',
    'ml' => 'ml-IN',
    'en' => tamilUi ? 'ta-IN' : 'en-IN',
    _ => 'en-IN',
  };
}

List<VoiceMilkEntry> _loadVoiceDraft() {
  final raw = settingValue(_voiceDraftKey, const []);
  if (raw is! List) return [];
  return raw.map(VoiceMilkEntry.fromMap).whereType<VoiceMilkEntry>().toList();
}

Future<void> _storeVoiceDraft(List<VoiceMilkEntry> entries) async {
  try {
    if (entries.isEmpty) {
      if (Hive.isBoxOpen('settings')) {
        await Hive.box('settings').delete(_voiceDraftKey);
      }
    } else {
      await setSetting(_voiceDraftKey, entries.map((e) => e.toMap()).toList());
    }
  } catch (_) {}
}

/// Writes voice entries into the ranch's milk records, each with the time it
/// was spoken and the milking session that time belongs to.
Future<int> saveVoiceMilkEntries(List<VoiceMilkEntry> entries) async {
  if (!canRecordEntries) throw StateError('Ranch entry permission required');
  final box = Hive.box('milk_records');
  final settings = Hive.box('settings');
  final draft = settings.get(_voiceDraftKey);
  final now = DateTime.now();
  final rows = <String, Map<String, dynamic>>{};
  for (final e in entries) {
    final key = 'voice_${sha256.convert(utf8.encode(e.id))}';
    if (box.containsKey(key)) continue;
    final cow = milkCowByName(e.cow);
    final at = e.at;
    if (e.id.isEmpty ||
        rows.containsKey(key) ||
        cow == null ||
        (e.requiresSessionConfirmation && e.sessionOverride == null) ||
        !validMilkQuantity(e.litres) ||
        !const {'Morning', 'Evening'}.contains(e.session) ||
        at.year < 1900 ||
        at.year > 9999 ||
        DateTime(at.year, at.month, at.day).isAfter(now)) {
      throw StateError('Review cow, litres, date and session before saving');
    }
    rows[key] = {
      ...milkRecord(cow, e.litres, at, e.session, ''),
      'source': 'voice',
      'cloudId': key,
    };
  }
  if (rows.isNotEmpty) await box.putAll(rows);
  final submittedIds = entries.map((entry) => entry.id).toSet();
  if (sameSyncValue(draft, settings.get(_voiceDraftKey)) &&
      _loadVoiceDraft().every((entry) => submittedIds.contains(entry.id))) {
    await _storeVoiceDraft(const []);
  }
  return rows.length;
}

// --- old drafts ------------------------------------------------------------------

/// A voice draft is old when its newest entry is from another day or
/// milking, or more than three hours ago: the owner decides what to do
/// with it before anything else happens.
bool voiceDraftIsStale(List<VoiceMilkEntry> entries, DateTime now) {
  if (entries.isEmpty) return false;
  final last = entries.map((e) => e.at).reduce((a, b) => a.isAfter(b) ? a : b);
  return now.difference(last) > const Duration(hours: 3) ||
      _dayOf(last) != _dayOf(now) ||
      milkSessionForTime(last) != milkSessionForTime(now);
}

/// What to do with unsaved voice entries: "save", "discard" or "review".
/// The dialog cannot be dismissed: the owner must choose.
Future<String> askAboutVoiceDraft(
  BuildContext context,
  List<VoiceMilkEntry> entries, {
  bool review = true,
}) async {
  final total = entries.fold<double>(0, (s, e) => s + e.litres);
  final cows = entries.map((e) => e.cow).toSet().length;
  final first = entries
      .map((e) => e.at)
      .reduce((a, b) => a.isBefore(b) ? a : b);
  final day = _dayOf(first) == todayDate()
      ? bi('today', 'இன்று')
      : bi('on ${_dayOf(first)}', '${_dayOf(first)} அன்று');
  final choice = await showCupertinoDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (context) => CupertinoAlertDialog(
      title: Text(bi('Unsaved voice entries', 'சேமிக்காத குரல் பதிவுகள்')),
      content: Text(
        bi(
          'From $day ${_clock(first)}: $cows cows · ${formatLitres(total)}. Save them with their own time, or delete them?',
          '$day ${_clock(first)} முதல்: $cows மாடு · ${formatLitres(total)}. அவற்றின் நேரத்துடன் சேமிக்கவா, நீக்கவா?',
        ),
      ),
      actions: [
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(context).pop('save'),
          child: Text(bi('Save', 'சேமி')),
        ),
        if (review)
          CupertinoDialogAction(
            onPressed: () => Navigator.of(context).pop('review'),
            child: Text(bi('Check and edit', 'பார்த்து திருத்து')),
          ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.of(context).pop('discard'),
          child: Text(bi('Delete', 'நீக்கு')),
        ),
      ],
    ),
  );
  return choice ?? 'review';
}

/// Before typing milk by hand: unsaved voice entries are saved or deleted
/// first, so nothing is entered twice or left hanging.
Future<void> settleVoiceDraftBeforeManual(BuildContext context) async {
  final draft = _loadVoiceDraft();
  if (draft.isEmpty || !context.mounted) return;
  final choice = await askAboutVoiceDraft(context, draft, review: false);
  if (choice == 'save') {
    final int count;
    try {
      count = await saveVoiceMilkEntries(draft);
    } on StateError {
      if (context.mounted) {
        snack(
          context,
          bi(
            'Review the voice draft before saving',
            'குரல் வரைவைக் சரிபாருங்கள்',
          ),
          tone: SnackTone.error,
        );
      }
      return;
    }
    VoiceDiagnostics.log('draft_saved', {'entries': count, 'from': 'manual'});
    if (context.mounted) {
      snack(
        context,
        bi('Saved $count entries', '$count பதிவுகள் சேமிக்கப்பட்டன'),
        tone: SnackTone.success,
      );
    }
  } else {
    await _storeVoiceDraft(const []);
    VoiceDiagnostics.log('draft_discarded', {'entries': draft.length});
  }
}

// --- cow names -----------------------------------------------------------------

/// Other spellings of each cow's name (its saved Tamil and English names),
/// so "லட்சுமி" and "Lakshmi" both find the cow.
/// Other names of each cow: its Tamil and English names and, when
/// [learned], the spellings learned from the owner's recordings.
Map<String, List<String>> cowNameAliases({bool learned = true}) {
  final aliases = <String, List<String>>{};
  if (!Hive.isBoxOpen('animals')) return aliases;
  final cloud = learned ? cloudCowAliases() : const <String, List<String>>{};
  for (final animal in animals()) {
    final name = txt(animal, 'name').trim();
    if (name.isEmpty) continue;
    final extra = <String>{
      for (final n in [
        txt(animal, 'nameTamil'),
        txt(animal, 'nameEnglish'),
        ...?cloud[name],
      ])
        if (n.trim().isNotEmpty && n.trim() != name) n.trim(),
    };
    if (extra.isNotEmpty) aliases[name] = extra.toList();
  }
  return aliases;
}

/// The cow's name in Tamil letters for speaking: its saved Tamil name, else
/// a transliteration.
String tamilCowName(String cow) {
  if (Hive.isBoxOpen('animals')) {
    for (final animal in animals()) {
      if (txt(animal, 'name') != cow) continue;
      final tamil = txt(animal, 'nameTamil').trim();
      if (tamil.isNotEmpty) return tamil;
    }
  }
  return nameInLanguage(cow, true);
}

// --- Tamil phrasing ------------------------------------------------------------

/// "மைனா" → "மைனாவுக்கு", "பொன்னி" → "பொன்னிக்கு", "ராஜன்" → "ராஜனுக்கு".
String tamilDative(String name) {
  if (name.isEmpty) return name;
  if (!RegExp(r'[஀-௿]$').hasMatch(name)) return '$name-க்கு';
  if (name.endsWith('்')) {
    return '${name.substring(0, name.length - 1)}ுக்கு';
  }
  if (RegExp('[ிீைெே]\$').hasMatch(name)) return '$nameக்கு';
  return '$nameவுக்கு';
}

/// "மைனா" → "மைனாவா", "பொன்னி" → "பொன்னியா".
String tamilQuestion(String name) {
  if (name.isEmpty) return name;
  if (!RegExp(r'[஀-௿]$').hasMatch(name)) return '$name-ஆ';
  if (name.endsWith('்')) return '${name.substring(0, name.length - 1)}ா';
  if (RegExp('[ிீைெே]\$').hasMatch(name)) return '$nameயா';
  return '$nameவா';
}

String _litreWord(double v) {
  final rounded = (v * 100).round() / 100;
  return rounded == rounded.roundToDouble()
      ? rounded.toStringAsFixed(0)
      : rounded.toString();
}

/// What VIMO says: Tamil script, the same in Latin letters (for phones with
/// no Tamil voice), and English.
class _Say {
  final String ta, tanglish, en;
  const _Say(this.ta, this.tanglish, this.en);
}

enum _VoicePhase { sleeping, awake, askCow, askLitres, confirmAdd, confirmUndo }

/// Every animal of the ranch by name, for "that is a calf" style answers.
List<RanchAnimalName> ranchAnimalNames() => [
  for (final a in animals(all: true))
    if (txt(a, 'name').trim().isNotEmpty)
      RanchAnimalName(
        txt(a, 'name').trim(),
        type: txt(a, 'type'),
        male: txt(a, 'gender', 'Female') == 'Male',
        status: txt(a, 'status', 'Active'),
      ),
];

/// One of the owner's own milking cows, for examples on screen.
String exampleCowName() {
  final cows = cowNames();
  return cows.isEmpty ? 'Lakshmi' : cows.first;
}

/// A milking cow whose milking has stopped (Dry).
bool isDryCow(String name) => animalsBy('cow').any(
  (a) =>
      txt(a, 'name').trim().toLowerCase() == name.trim().toLowerCase() &&
      txt(a, 'milkingStopDate').isNotEmpty,
);

/// The words Gemini gave as the cow's name in its reading, if any.
String? cowWordsOfReading(Object? reading) {
  if (reading is! Map) return null;
  final entries = reading['entries'];
  if (entries is! List || entries.isEmpty || entries.first is! Map) return null;
  final entry = entries.first as Map;
  for (final key in const ['cowWords', 'cow']) {
    final value = entry[key];
    if (value is String && value.trim().isNotEmpty && value.trim().length <= 40) {
      return value.trim();
    }
  }
  return null;
}

class _Pending {
  String? cow;

  /// The name was not a milking cow: what it was (calf, bull, sold...).
  SpokenAnimal? spoken;
  double? litres;
  bool cowSure = false;
  List<String> choices = const [];

  /// The choices VIMO last asked about: asked again, it numbers them.
  String? askedChoices;
  List<double> quantities = const [];
  bool needsConfirmation = false;
  String? session;
  bool yesterday = false;
  final List<String> heard = [];
}

enum _LineKind { me, vimo, entry, note }

class _Line {
  final _LineKind kind;
  final String text;
  final String? entryId;
  final DateTime at;
  _Line(this.kind, this.text, {this.entryId}) : at = DateTime.now();
}

// --- the screen ----------------------------------------------------------------

/// Previews and browser checks: use VIMO's own capture everywhere.
@visibleForTesting
bool debugVoiceCapture = false;

/// Tests replace the capture backend and speech-to-text service.
@visibleForTesting
CaptureBackend? Function()? debugCaptureBackend;
@visibleForTesting
SpeechToTextService? debugSpeechToText;

/// Speech-to-text for the iPhone capture path: Gemini through the owner's
/// bridge (Free Tier), for a person who turned on VIMO AI. Not set up:
/// says so, and Manual Entry stays open.
SpeechToTextService voiceSpeechToText() =>
    debugSpeechToText ?? GeminiSpeechToText();

/// Tests replace the live-words source.
@visibleForTesting
LiveWords? debugLiveWords;

/// Live words while speaking (VIMO Voice 2.0): only when this phone chose
/// it and the bridge allows it; otherwise sentence by sentence as before.
LiveWords voiceLiveWords() => debugLiveWords ?? BridgeLiveWords();

class VoiceMilkScreen extends StatefulWidget {
  const VoiceMilkScreen({super.key});

  @override
  State<VoiceMilkScreen> createState() => _VoiceMilkScreenState();
}

class _VoiceMilkScreenState extends State<VoiceMilkScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  /// The ear: the phone's speech service, or VIMO's offline model when the
  /// owner turned it on and its pack is installed.
  VoiceEngine? _engine;
  final List<StreamSubscription<Object?>> _engineSubs = [];

  /// Cancels listening without waiting (the engine may not exist yet).
  Future<void> _cancelEar() async {
    _recognizerWatch?.cancel();
    await _engine?.cancel();
  }
  final _events=ValueNotifier<VoiceEventKind?>(null);
  bool _saveFailed=false,_hearing=false;
  bool get _living => companionFlag('vimoLivingMascot') &&
      (kDebugMode || (canManageRanch && companionFlag('mascotLab')));
  RenderTier get _tier => DevicePerformance.fast ? RenderTier.low :
      MediaQuery.devicePixelRatioOf(context)>=2.5 ? RenderTier.high : RenderTier.mid;
  void _feedback(int pattern) {
    if (kIsWeb) {
      webFeedback(pattern);
    } else if (pattern==0) {
      HapticFeedback.lightImpact();
    } else {
      HapticFeedback.mediumImpact();
    }
  }
  void _signal(VoiceEventKind event){
    if(!_living || !mounted)return;
    _events.value=null;
    _events.value=event;
  }
  VoiceState get _projected {
    final controller=_capture?.controller;
    return VoiceSession.project(
      hidden:!_foreground,interrupted:controller?.phase==CapturePhase.interrupted,
      quota:_captureNeed=='capture-quota',offline:_captureNeed=='capture-offline',
      error:_micError!=null || (_captureNeed?.startsWith('capture-')??false),
      playing:_out.status.value==SpeechStatus.playing,
      connecting:controller?.phase==CapturePhase.connecting||_connectingMic,
      needsTap:_captureNeed!=null,softIdle:_resting,
      thinking:_geminiBusy, processing:_thinking,
      receiving:_partial.isNotEmpty, hearing:_hearing,
      asking:_phase==_VoicePhase.askCow || _phase==_VoicePhase.askLitres,
      confirming:_phase==_VoicePhase.confirmAdd || _phase==_VoicePhase.confirmUndo,
      ready:controller==null?_listeningNow:controller.phase==CapturePhase.listening,
      running:_running,
    ).state;
  }
  final _out = VoiceOut();
  bool _replyBusy = false, _noVoice = false;
  bool get _v2 => companionFlag('voiceOutV2') || _living;
  void _playbackChanged() {
    if (mounted) setState(()=>_speaking = _out.status.value == SpeechStatus.playing);
  }
  final FlutterTts _tts = FlutterTts();
  final ScrollController _scroll = ScrollController();
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  /// A beat each time new words arrive, so the orb answers the voice the
  /// way Siri does, even where the browser reports no sound level.
  late final AnimationController _hear = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );

  late final _celebrate = AnimationController(
    vsync: this, duration: const Duration(milliseconds: 940),
  );

  String _locale = _defaultVoiceLocale();
  _VoicePhase _phase = _VoicePhase.sleeping;
  _Pending? _pending;
  final List<VoiceMilkEntry> _entries = [];

  final List<_Line> _lines = [];

  bool _running = false;
  bool _initialised = false;
  bool _starting = false;
  bool _listeningNow = false;
  bool _speaking = false;
  bool _report = false;
  bool _askingDraft = false;
  DateTime? _retriedAt;
  bool _saving = false;
  bool _tamilVoice = false;
  bool _finishAfterSpeech = false;
  String? _micError;

  /// Why the microphone cannot be used, when it is a permission matter: the
  /// error card then offers "Allow microphone" or "Open Settings".
  _MicProblem? _micProblem;
  String _partial = '';
  final _level = ValueNotifier<double>(0);
  int _speechEpoch = 0;
  Map<String, String>? _tamilSpeaker;
  List<String> _speakerNames = const [];
  bool _foreground = true;
  bool _connectingMic = false;
  Timer? _recognizerWatch;
  int _startFailures = 0;

  // Some native recognizers finish a listen interval without sending done.
  // Only the system recognizer is recycled. Web capture owns one stream.
  void _watchRecognizer(VoiceEngine engine) {
    _recognizerWatch?.cancel();
    if (engine is! SystemSpeechEngine || !_foreground || !_running) return;
    _recognizerWatch = Timer(const Duration(seconds: 59), () async {
      if (!mounted || !_foreground || !_running || _report || _speaking ||
          _replyBusy || _geminiBusy || _micError != null || engine != _engine) { return; }
      try {
        await engine.cancel().timeout(const Duration(seconds: 1));
      } catch (_) {}
      if (mounted && engine == _engine) _scheduleListen();
    });
  }
  String _lastFinal = '';
  DateTime _lastFinalAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _errorStreak = 0;

  Timer? _restart;
  Timer? _sleep;

  // Interim captions never commit a command. Only a final reaches dialogue.
  bool _resting=false;
  bool get _adaptive => kIsWeb && !debugVoiceCapture;
  bool get _soft => _adaptive && companionFlag('softIdle');
  String _caption='';
  bool _captionFinal=false;
  void _showWords(String words,{bool done=false}){
    _caption=words;
    _captionFinal=done;
  }
  String get _mode {
    if (_quotaBlocked) return _quotaText;
    if (_captureNeed=='capture-offline') return 'இணையம் இல்லை';
    if (_resting) return 'மைக் தயார் — பேசினால் எழுந்துவிடுவேன்';
    if (_capture?.controller.liveState=='open' || (_capture==null && _partial.isNotEmpty)) {
      return 'நேரலை எழுத்து';
    }
    return 'பேசி முடித்ததும் எழுத்து';
  }
  void _onset() {
    if(!mounted || !_foreground || !_running)return;
    setState(()=>_hearing=true);
    _listenStartedAt=DateTime.now();
    _firstWordsLogged=false;
    if (_resting) {
      _resting=false;
      _wake(silent:true);
    }
    _voiceActivity();
  }
  bool _softPause(){
    if (!_soft || _resting || _capture==null || !_running || _replyBusy ||
        _speaking || _thinking || _geminiBusy || !captureSoftSleep(true)) { return false; }
    _sleep?.cancel();
    _offTopic=0;
    _capture!.controller.endSpeaking();
    setState((){_resting=true;_phase=_VoicePhase.sleeping;_partial='';});
    final minutes=toInt(settingValue(accountSetting('softIdleMinutes'),5)).clamp(1,15);
    _sleep=Timer(Duration(minutes:minutes),(){
      if(mounted && _resting) _pauseCapture('paused-idle');
    });
    return true;
  }
  DateTime? _listenStartedAt;
  bool _engineFactsLogged = false;
  bool _firstWordsLogged = false;
  double? _lastConfidence;

  /// The sentence already acted on in this listening session.
  String _consumed = '';
  Future<void> _speech = Future.value();

  final Map<String, TextEditingController> _litreFields = {};

  /// iPhone web (Safari and the Home Screen app): VIMO's own capture, one
  /// microphone owner, opened only from the owner's tap. Apple's speech
  /// service has no Tamil and is blocked in the Home Screen app.
  bool get _wantCapture =>
      debugVoiceCapture ||
      (kIsWeb && (_browserRuntime.appleMobile ||
        (defaultTargetPlatform==TargetPlatform.android && companionFlag('captureEverywhere') &&
         GeminiSpeechToText().configured)) && webCaptureBackend() != null);

  CaptureVoiceEngine? get _capture {
    final engine = _engine;
    return engine is CaptureVoiceEngine ? engine : null;
  }

  /// What the capture card asks for: 'start', 'resume', 'tap', or an error
  /// code ('capture-denied', ...). Null when nothing is needed.
  String? _captureNeed;

  /// The platform said this was a call (native only; never on the web).
  bool _captureCall = false;

  void _listenTo(VoiceEngine engine) => _engineSubs.addAll([
    engine.results.listen(_onResult),
    engine.statuses.listen(_onStatus),
    engine.errors.listen(_onError),
    engine.soundLevels.listen((level) {
      if (mounted && _foreground) _level.value = level;
    }),
  ]);

  /// Lets go of the current ear so the next start picks the right one.
  Future<void> _dropEngine() async {
    for (final sub in _engineSubs) {
      unawaited(sub.cancel());
    }
    _engineSubs.clear();
    final old = _engine;
    _engine = null;
    _initialised = false;
    if (old != null) _quietly(old.dispose);
  }

  bool get _tamilReplies => _locale.startsWith('ta');

  @override
  void initState() {
    // What VIMO learned from the owner's recordings, for this session.
    unawaited(refreshVoiceLessons());
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _out.status.addListener(_playbackChanged);
    _entries.addAll(_loadVoiceDraft());
    if (_entries.isNotEmpty) {
      _lines.add(
        _Line(
          _LineKind.note,
          bi(
            '${_entries.length} unsaved entries restored',
            'சேமிக்காத ${_entries.length} பதிவுகள் மீட்கப்பட்டன',
          ),
        ),
      );
      for (final e in _entries) {
        _lines.add(_Line(_LineKind.entry, '', entryId: e.id));
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _settleOldDraft();
      if (mounted && !_report) await _start();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context) || !TickerMode.of(context)) {
      _breath.stop();
    } else if (!_breath.isAnimating) {
      _breath.repeat(reverse: true);
    }
  }

  /// An old draft (another day or milking, or hours ago) is not silently
  /// continued: the owner saves it, checks it, or deletes it first.
  Future<void> _settleOldDraft() async {
    if (_askingDraft || !voiceDraftIsStale(_entries, DateTime.now())) return;
    _askingDraft = true;
    _restart?.cancel();
    _quietly(_cancelEar);
    final choice = await askAboutVoiceDraft(context, _entries);
    _askingDraft = false;
    if (!mounted) return;
    VoiceDiagnostics.log('draft_choice', {
      'choice': choice,
      'entries': _entries.length,
    });
    switch (choice) {
      case 'save':
        final total = _entries.fold<double>(0, (s, e) => s + e.litres);
        final int count;
        try {
          count = await saveVoiceMilkEntries(_entries);
        } on StateError {
          if (mounted) _openReport();
          return;
        }
        if (!mounted) return;
        setState(() {
          _entries.clear();
          _lines.clear();
        });
        snack(
          context,
          bi(
            'Saved $count entries · ${formatLitres(total)}',
            '$count பதிவுகள் சேமிக்கப்பட்டன · ${formatLitres(total)}',
          ),
          tone: SnackTone.success,
        );
      case 'discard':
        await _storeVoiceDraft(const []);
        if (!mounted) return;
        setState(() {
          _entries.clear();
          _lines.clear();
        });
      default:
        _openReport();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _running = false;
    _restart?.cancel();
    _sleep?.cancel();
    for (final sub in _engineSubs) {
      unawaited(sub.cancel());
    }
    final engine = _engine;
    _capture?.controller.stop('navigation');
    // Audio and readings of unconfirmed sentences never outlive the screen.
    GeminiSpeechToText.forgetReadings();
    if (engine != null) _quietly(engine.dispose);
    _quietly(_tts.stop);
    _keepAwake(false);
    _speechEpoch++;
    _recognizerWatch?.cancel();
    _level.dispose();
    _breath.dispose();
    _hear.dispose();
    _out.status.removeListener(_playbackChanged);
    _out.cancel();
    _out.status.dispose();
    _out.lips.dispose();
    _events.dispose();
    _celebrate.dispose();
    _scroll.dispose();
    for (final c in _litreFields.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A permission sheet produces inactive even while the page is visible.
    // Background, pagehide and real audio interruptions still release input.
    if (state == AppLifecycleState.inactive &&
        (_capture?.controller.phase == CapturePhase.connecting || _connectingMic)) {
      return;
    }
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      // Capture never resumes by itself: the card asks for a tap.
      if (_capture != null) return;
      // The phone may have taken the permission back while VIMO was away
      // ("Only this time"), or the owner may have just allowed it in
      // Settings: check again before listening.
      if (_report) return;
      if (voiceDraftIsStale(_entries, DateTime.now())) {
        unawaited(_settleOldDraft());
        return;
      }
      if (!_connectingMic && (_running || _micProblem != null)) unawaited(_resumeMic());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive || state == AppLifecycleState.detached) {
      // Never listen in the background or on the lock screen. The capture
      // path also stops itself on pagehide/visibility; this covers the
      // Flutter side and the other engines.
      final capture = _capture;
      if (capture != null) {
        if (capture.controller.open ||
            capture.controller.phase == CapturePhase.connecting) {
          capture.controller.interrupt(CaptureInterruption('lifecycle-${state.name}'));
        }
        return;
      }
      _recognizerWatch?.cancel();
      _restart?.cancel();
      _sleep?.cancel();
        _quietly(_cancelEar);
      _out.cancel();
      _replyBusy = false;
      _speechEpoch++;
      _quietly(_tts.stop);
    }
  }

  // --- microphone permission ----------------------------------------------------

  /// Checks (and, with [ask], requests) the microphone. Shows the matching
  /// error card and returns false when listening cannot start.
  Future<bool> _checkMic({bool ask = true}) async {
    final access = await ensureMicPermission(speech: true, ask: ask);
    if (!mounted) return false;
    if (access.isGranted) {
      if (_micProblem != null) {
        setState(() {
          _micProblem = null;
          _micError = null;
        });
      }
      return true;
    }
    _showMicProblem(switch (access) {
      MicAccess.permanentlyDenied
          when MicPermission.backend.platform == 'web' =>
        _MicProblem.browserBlocked,
      MicAccess.permanentlyDenied ||
      MicAccess.restricted => _MicProblem.blocked,
      MicAccess.unsupported => _MicProblem.unsupported,
      _ => _MicProblem.denied,
    });
    return false;
  }

  void _showMicProblem(_MicProblem problem) {
    final retried = _retriedAt;
    if (retried != null &&
        DateTime.now().difference(retried) < const Duration(seconds: 12) &&
        mounted) {
      _retriedAt = null;
      snack(
        context,
        bi(
          'Still not working. Follow the steps on the card, or type the entry.',
          'இன்னும் வேலை செய்யவில்லை. card-இல் உள்ள படிகளைப் பின்பற்றுங்கள், அல்லது கையால் பதிவு செய்யுங்கள்.',
        ),
        tone: SnackTone.error,
      );
    }
    _running = false;
    _restart?.cancel();
    _quietly(_cancelEar);
    setState(() {
      _micProblem = problem;
      _micError = switch (problem) {
        _MicProblem.denied => bi(
          'VIMO needs the microphone to hear you. Tap Allow microphone.',
          'உங்களைக் கேட்க VIMO-க்கு மைக் அனுமதி தேவை. "அனுமதி கொடு" தட்டுங்கள்.',
        ),
        _MicProblem.blocked => bi(
          'The microphone is turned off for VIMO. Open Settings, tap Permissions, then Microphone, and choose Allow.',
          'VIMO-க்கு மைக் அணைக்கப்பட்டுள்ளது. Settings திறந்து Permissions → Microphone → Allow தேர்வு செய்யுங்கள்.',
        ),
        _MicProblem.browserBlocked => bi(
          'This browser blocked the microphone for VIMO. Tap the lock icon next to the address, open Site settings, set Microphone to Allow, then reload the page.',
          'இந்த browser VIMO-க்கு மைக்கைத் தடுத்துள்ளது. முகவரிக்கு அருகில் உள்ள பூட்டு ஐகானைத் தட்டி, Site settings → Microphone → Allow செய்து, பக்கத்தை reload செய்யுங்கள்.',
        ),
        _MicProblem.speechService => _speechServiceHelp(),
        _MicProblem.unsupported => bi(
          'This device cannot use the microphone here. On a computer use Google Chrome; on a phone use the VIMO app or Chrome.',
          'இந்தக் கருவியில் மைக் பயன்படுத்த முடியாது. கணினியில் Google Chrome; போனில் VIMO app அல்லது Chrome பயன்படுத்துங்கள்.',
        ),
      };
    });
  }

  /// Where to turn speech recognition on, for the device in hand.
  String _speechServiceHelp() {
    if (kIsWeb && _browserRuntime.appleMobile) {
      return _browserRuntime.standaloneApp
          ? bi(
              'On iPhone, voice does not work in VIMO opened from the Home Screen. Open my-ranch-sync.web.app in Safari, or turn on Dictation: Settings → General → Keyboard → Enable Dictation.',
              'iPhone-இல் Home Screen-இலிருந்து திறந்த VIMO-வில் குரல் வேலை செய்யாது. Safari-இல் my-ranch-sync.web.app திறங்கள், அல்லது Dictation-ஐ இயக்குங்கள்: Settings → General → Keyboard → Enable Dictation.',
            )
          : bi(
              'On iPhone, voice needs Dictation. Open the iPhone Settings app → General → Keyboard → turn on Enable Dictation, then tap Try again.',
              'iPhone-இல் குரலுக்கு Dictation தேவை. iPhone Settings app → General → Keyboard → Enable Dictation இயக்கி, "மீண்டும் முயற்சி" தட்டுங்கள்.',
            );
    }
    if (kIsWeb) {
      return bi(
        'This browser\'s speech service is off. Use Google Chrome, allow the microphone for this site, then tap Try again.',
        'இந்த browser-இன் குரல் சேவை இயங்கவில்லை. Google Chrome பயன்படுத்துங்கள், இந்தத் தளத்துக்கு மைக் அனுமதி கொடுத்து, "மீண்டும் முயற்சி" தட்டுங்கள்.',
      );
    }
    return bi(
      'VIMO has the microphone, but the phone\'s speech service does not. Open Settings, Apps, Google (or Speech Recognition & Synthesis), Permissions, and allow the microphone.',
      'VIMO-க்கு மைக் அனுமதி உள்ளது; ஆனால் போனின் குரல் அறிதல் சேவைக்கு இல்லை. Settings → Apps → Google (அல்லது Speech Recognition & Synthesis) → Permissions → Microphone அனுமதி கொடுங்கள்.',
    );
  }

  /// "Type instead": voice is not available, so go to the milk form, after
  /// the unsaved voice entries are saved or deleted.
  Future<void> _typeInstead() async {
    final navigator = Navigator.of(context);
    if (_entries.isNotEmpty) {
      await settleVoiceDraftBeforeManual(context);
      _entries.clear();
    }
    if (!mounted) return;
    navigator.pushReplacement(
      LiquidRoute<void>(builder: (_) => const AddEntryScreen()),
    );
  }

  /// "Allow microphone": ask again (shows the pop-up when the phone still
  /// allows it), then carry on listening.
  Future<void> _retryMic() async {
    _retriedAt = DateTime.now();
    if (!await _checkMic()) return;
    if (!mounted) return;
    if (!_initialised) {
      await _start();
      return;
    }
    setState(() => _micError = null);
    _running = true;
    _scheduleListen();
  }

  Future<void> _resumeMic() async {
    if (!await _checkMic(ask: false)) return;
    if (!mounted || !_foreground || _report) return;
    if (!_initialised) {
      await _start();
      return;
    }
    _running = true;
    _scheduleListen(const Duration(milliseconds: 400));
  }

  /// The recogniser reported a permission error: find out whose permission
  /// is missing, VIMO's or the phone's speech service's.
  Future<void> _onPermissionError(String code) async {
    final access = await ensureMicPermission(speech: true, ask: false);
    if (!mounted) return;
    if (access.isGranted) {
      _showMicProblem(_MicProblem.speechService);
    } else {
      await _checkMic(ask: false);
    }
  }

  bool get _canSwitchToEar => false;

  Future<void> _switchToEar(String reason) async {}

  // --- start, listen, speak ----------------------------------------------------

  Future<void> _start() async {
    if (_connectingMic || !_foreground) return;
    _connectingMic = true;
    try {
      await _startSession();
    } finally {
      _connectingMic = false;
    }
  }

  Future<void> _startSession() async {
    if (!canRecordEntries) {
      setState(
        () => _micError = bi(
          'Your ranch role does not allow adding entries',
          'உங்கள் பொறுப்பில் பதிவு சேர்க்க அனுமதி இல்லை',
        ),
      );
      return;
    }
    if (_wantCapture) {
      await _prepareCapture();
      return;
    }
    // Never trust the recogniser's remembered start: check the permission
    // itself, asking with the system pop-up when it is still possible.
    if (!await _checkMic()) return;
    await _setupVoice();
    bool ok = false;
    try {
      if (_engine == null) {
        final (engine, started) = await createVoiceEngine(
          log: VoiceDiagnostics.log,
        );
        _engine = engine;
        ok = started;
        _listenTo(engine);
      } else {
        ok = await _engine!.initialize();
      }
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    if (!ok) {
      setState(
        () => _micError = bi(
          'Microphone or speech recognition is not available. Allow the microphone, and on a computer use Google Chrome.',
          'மைக் அல்லது குரல் அறிதல் கிடைக்கவில்லை. மைக் அனுமதி கொடுங்கள்; கணினியில் Google Chrome பயன்படுத்துங்கள்.',
        ),
      );
      return;
    }
    _initialised = true;
    _running = true;
    VoiceDiagnostics.log('voice_session_start', {
      'appVersion': vimoAppVersion,
      'platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
      'appLanguage': appLanguage.mode,
      'voiceLocale': _locale,
      'engine': _engine?.name ?? 'system',
      'tamilVoice': _tamilVoice,
      'cows': cowNames().length,
    });
    unawaited(_logLocales());
    _micError = null;
    _micProblem = null;
    _keepAwake(true);
    if (cowNames().isEmpty) {
      _line(
        _LineKind.note,
        bi(
          'Add a cow before recording milk.',
          'பால் பதிவுக்கு முதலில் மாடு சேர்க்கவும்.',
        ),
      );
    }
    _say(
      const _Say(
        'தயார். ஹே விமோ சொல்லுங்க.',
        'Ready. Hey Vimo sollunga.',
        'Ready. Say Hey Vimo.',
      ),
    );
  }

  /// Capture path: builds the engine without touching the microphone and
  /// shows "Start listening". The microphone opens only from that tap.
  Future<void> _prepareCapture() async {
    if (_capture == null) {
      await _dropEngine();
      final backend = debugCaptureBackend?.call() ?? webCaptureBackend();
      if (backend == null) {
        if (mounted) setState(() => _captureNeed = 'capture-unsupported');
        return;
      }
      final controller = VoiceCaptureController(
        backend: backend,
        speechToText: voiceSpeechToText(),
        locale: _locale,
        hints: voiceHotwords(),
        log: VoiceDiagnostics.log,
        live: voiceLiveWords(),
        onDemand:_adaptive,
        keepClip: GeminiSpeechToText.rememberClip,
      );
      final engine = CaptureVoiceEngine(controller);
      _engine = engine;
      _listenTo(engine);
      // Every phase change redraws the status (connecting, processing...).
      var previous = controller.phase;
      _engineSubs.add(controller.phases.listen((phase) {
        // A sentence finished without words (nothing said, or asked again):
        // its live words leave the screen.
        final cleared = previous == CapturePhase.processing &&
            phase == CapturePhase.listening;
        previous = phase;
        if (mounted) {
          setState(() {
            if (cleared) _partial = '';
          });
        }
      }));
      _engineSubs.add(controller.activity.listen((_) => _onset()));
      _engineSubs.add(controller.missed.listen((_){
        if(mounted)setState(()=>_hearing=false);
        _onMissed();
      }));
      _engineSubs.add(controller.backend.events.listen((e){
        if(mounted && e is CapturePhaseEvent && e.phase=='speech-end' &&
            controller.isCurrent(e.generation)){setState(()=>_hearing=false);}
      }));
    }
    // The Tamil speaking voice is separate: failing to find one leaves
    // text replies and the microphone working.
    unawaited(_setupVoice());
    // Gemini hearing depends on this person's choice in Drive: read it first.
    if (VoiceDriveState.lastSync == null) await refreshVoiceLessons();
    if (!mounted) return;
    if (_v2) unawaited(VoiceBank.warm(()=>mounted && _foreground && !_report));
    final ready = await _capture!.initialize();
    if (!mounted) return;
    setState(() {
      _initialised = true;
      _micError = null;
      _micProblem = null;
      _captureNeed = ready
          ? 'start'
          : (_capture!.controller.backend.supported
                ? 'capture-recognitionUnavailable'
                : 'capture-unsupported');
    });
    VoiceDiagnostics.log('capture_prepared', {
      'appVersion': vimoAppVersion,
      'standalone': _browserRuntime.standaloneApp,
      'asr': voiceSpeechToText().name,
      'need': _captureNeed,
    });
  }

  /// The owner's tap: Start listening, Resume listening, or Safari's extra
  /// tap. Synchronous up to the platform call, so the gesture counts.
  void _tapCapture() {
    final capture = _capture;
    if (capture == null) return;
    final controller = capture.controller;
    if (!_foreground || controller.open || controller.phase == CapturePhase.connecting) return;
    controller.hints = voiceHotwords();
    controller.locale = _locale;
    final need = _captureNeed;
    _offTopic = 0;
    _consumed = '';
    _quickChecked = '';
    if (_v2) primeWebVoice(companionFlag('silentReplies',true),false);
    if (_quotaBlocked) {setState(()=>_captureNeed='capture-quota');return;}
    if(_v2)_feedback(0);
    controller.startFromTap();
    if (_adaptive) configureCapture(controller.live?.enabled==true);
    VoiceDiagnostics.log('capture_tap', {'need': need});
    setState(() {
      _resting = false;
      _captureNeed = null;
      _captureCall = false;
      _micError = null;
    });
    _running = true;
    _keepAwake(true);
    // Late: when the microphone is really live, greet once.
    late final StreamSubscription<CapturePhase> sub;
    sub = controller.phases.listen((phase) {
      if (phase == CapturePhase.listening) {
        unawaited(sub.cancel());
        if (!mounted) return;
        setState(() => _listeningNow = true);
        if (_v2) UiSound.play(UiSoundKind.ready);
        // The tap is the wake word: no "Hey Vimo" needed (and no Gemini
        // calls just to listen for it).
        _wake(silent: true);
        _say(const _Say(
          'கேட்கிறேன். மாடும் லிட்டரும் சொல்லுங்க.',
          'Ketkiren. Maadum litre-um sollunga.',
          'Listening. Say the cow and the litres.',
        ));
      } else if (phase != CapturePhase.connecting) {
        unawaited(sub.cancel());
      }
    });
  }

  /// Stops everything that belongs to the interrupted session: speech,
  /// pending Gemini answers, timers. Confirmed entries stay.
  void _onCaptureStopped(String need, {bool call = false}) {
    _running = false;
    _restart?.cancel();
    _sleep?.cancel();
    _out.cancel();
    _replyBusy = false;
    _quietly(_tts.stop);
    _speechEpoch++;
    _speech = Future.value();
    _geminiGeneration++;
    _geminiBusy = false;
    _consumed = '';
    _finishAfterSpeech = false;
    _keepAwake(false);
    if (!mounted) return;
    setState(() {
      _resting=false;
      _captureNeed = need;
      _captureCall = call;
      _listeningNow = false;
      _speaking = false;
      _partial = '';
      _level.value = 0;
    });
  }

  Future<void> _setupVoice() async {
    try {
      await _tts.awaitSpeakCompletion(true).timeout(const Duration(seconds: 1));
      const setup = Duration(seconds: 1);
      await _tts.setPitch(1.0).timeout(setup);
      await _tts.setVolume(1.0).timeout(setup);
      final available = await _tts.isLanguageAvailable('ta-IN').timeout(setup);
      _tamilVoice = available == true || available == 1;
      await _chooseSpeaker();
    } catch (_) {
      _tamilVoice = false;
    }
  }

  Future<void> _chooseSpeaker() async {
    try {
      final voices = await _tts.getVoices.timeout(const Duration(milliseconds: 650));
      if (!mounted || voices is! List) return;
      _speakerNames = {
        for (final v in voices.whereType<Map>())
          if (preferredTamilVoice([v], '') != null) '${v['name']}',
      }.toList();
      final best = preferredTamilVoice(voices, settingText(accountSetting('vimoTamilSpeaker'), ''));
      if (best != null) {
        _tamilSpeaker = best;
        _tamilVoice = true;
      }
    } catch (_) {
      // Safari may populate the list only after the first gesture.
    }
  }

  void _keepAwake(bool on) =>
      _quietly(on ? WakelockPlus.enable : WakelockPlus.disable);

  /// Runs a plugin call whose failure must never reach the person.
  static void _quietly(Future<dynamic> Function() call) {
    try {
      unawaited(call().catchError((_) => null));
    } catch (_) {}
  }

  void _scheduleListen([Duration delay = const Duration(milliseconds: 300)]) {
    _restart?.cancel();
    if (!mounted || !_foreground || !_running || _report || _geminiBusy) return;
    _restart = Timer(delay, _listen);
  }

  Future<void> _listen() async {
    if (!mounted || !_foreground || !_running || _report || _speaking || _replyBusy || _geminiBusy) return;
    if (_starting) {
      _scheduleListen();
      return;
    }
    final engine = _engine;
    if (engine == null || _micError != null || engine.isListening) return;
    _starting = true;
    _listenStartedAt = DateTime.now();
    _firstWordsLogged = false;
    _consumed = '';
    try {
      await engine.start(
        locale: _locale,
        // Names and words to favour: the wake word, cows, customers and the
        // owner's learned words.
        hotwords: voiceHotwords(),
        // A long first wait so silence does not restart the microphone
        // every second; shortened as soon as words arrive.
        pauseFor: const Duration(seconds: 12),
        listenFor: const Duration(seconds: 55),
      ).timeout(const Duration(seconds: 8));
      if (!mounted || !_foreground || !_running || engine != _engine || _report) {
        if (engine == _engine) _quietly(engine.cancel);
        return;
      }
      _startFailures = 0;
      _watchRecognizer(engine);
      if (!_engineFactsLogged) {
        _engineFactsLogged = true;
        VoiceDiagnostics.log('engine_facts', engine.facts);
      }
    } catch (_) {
      if (!mounted || !_foreground || engine != _engine || !_running) return;
      if (++_startFailures >= 3) {
        _startFailures = 0;
        _quietly(engine.cancel);
        setState(() => _micError = bi(
          'Tap the microphone to try again', 'மீண்டும் முயல மைக்கைத் தட்டுங்க',
        ));
      } else {
        _scheduleListen(Duration(seconds: _startFailures));
      }
    } finally {
      _starting = false;
    }
  }

  Future<void> _logLocales() async {
    try {
      final ids =
          await (_engine?.supportedLocales() ?? Future.value(<String>[]));
      VoiceDiagnostics.log('speech_locales', {
        'count': ids.length,
        'tamil': ids.any((id) => id.toLowerCase().startsWith('ta')),
        'locales': ids.take(40).toList(),
      });
    } catch (error) {
      VoiceDiagnostics.log('speech_locales_error', {'error': '$error'});
    }
  }

  /// VIMO's own ear is writing down what was said (a few seconds).
  bool get _thinking => _capture?.controller.phase == CapturePhase.processing;

  void _onStatus(String status) {
    VoiceDiagnostics.log('speech_status', {
      'status': status,
      if (_listenStartedAt != null && status != VoiceStatus.listening)
        'msListening': DateTime.now()
            .difference(_listenStartedAt!)
            .inMilliseconds,
    });
    if (!mounted) return;
    final listening = status == VoiceStatus.listening;
    if (!_foreground) return;
    if (listening != _listeningNow) setState(() => _listeningNow = listening);
    if (!listening) _recognizerWatch?.cancel();
    if (!listening && !_speaking) {
      _scheduleListen(
        Duration(milliseconds: 250 + 250 * _errorStreak.clamp(0, 8)),
      );
    }
  }

  void _onError(VoiceEngineError error) {
    if (!mounted) return;
    final message = error.code;
    if (message.startsWith(CaptureEngineCodes.prefix)) {
      VoiceDiagnostics.log('capture_error', {'code': message});
      final controller = _capture?.controller;
      if (message == CaptureEngineCodes.interrupted) {
        _onCaptureStopped('resume', call: controller?.interruption?.isCall ?? false);
      } else if (message == CaptureEngineCodes.needsTap) {
        // Safari's extra tap, or a timer asked to listen with no live mic.
        final p = controller?.phase;
        _onCaptureStopped(p == CapturePhase.needsTap ? 'tap' : (_captureNeed ?? 'start'));
      } else {
        _onCaptureStopped(message);
      }
      return;
    }
    VoiceDiagnostics.log('speech_error', {
      'code': message,
      'permanent': error.permanent,
      'phase': _phase.name,
    });
    if (const {
      'error_permission',
      'not-allowed',
      'service-not-allowed',
      'error_insufficient_permissions',
    }.contains(message)) {
      if (message == 'service-not-allowed' && _canSwitchToEar) {
        // The browser's speech service is blocked: VIMO's own ear.
        unawaited(_switchToEar(message));
        return;
      }
      _running = false;
      unawaited(_onPermissionError(message));
      return;
    }
    if (message == 'audio-suspended') {
      // The iPhone wants a tap before the microphone can be heard.
      setState(
        () => _micError = bi(
          'Tap the microphone to start listening',
          'கேட்கத் தொடங்க மைக்கைத் தட்டுங்கள்',
        ),
      );
      return;
    }
    if (const {
          'error_language_not_supported',
          'language-not-supported',
          'error_language_unavailable',
        }.contains(message) &&
        _canSwitchToEar) {
      // This browser cannot listen in this language: VIMO's own ear can.
      unawaited(_switchToEar(message));
      return;
    }
    if (const {
      'error_language_not_supported',
      'language-not-supported',
      'error_language_unavailable',
    }.contains(message)) {
      setState(
        () => _micError = bi(
          'This phone cannot listen in this language. Choose another language above.',
          'இந்த மொழியில் கேட்க இந்த போனில் வசதி இல்லை. மேலே வேறு மொழியைத் தேர்வு செய்யுங்கள்.',
        ),
      );
      return;
    }
    if (const {'error_network', 'network', 'error_server'}.contains(message)) {
      _errorStreak++;
      if (_errorStreak == 3) {
        _line(
          _LineKind.note,
          bi(
            'Voice needs the internet on this phone. Retrying…',
            'குரல் அறிதலுக்கு இணையம் தேவை. மீண்டும் முயற்சிக்கிறது…',
          ),
        );
      }
    }
  }

  void _onResult(VoiceHeard result) {
    if (!mounted || !_foreground || !_running || _speaking || _replyBusy || _report) return;
    final words = result.text.trim();
    if (words.isEmpty || words == _consumed) return;
    final engine = _engine;
    if (engine is SystemSpeechEngine) _watchRecognizer(engine);
    _voiceActivity();
    final alternatives = [words, ...result.alternatives];
    _lastConfidence = result.confidence;
    final capture = _capture;
    if (!result.isFinal && capture != null) {
      // Live words: shown as they come, never acted on. Only the final words
      // of the sentence (from the capture engine) enter the dialogue.
      _livePartial(capture.controller, words);
      return;
    }
    if (!result.isFinal) {
      // Keep the microphone open past VIMO's own end-of-sentence pause.
      _engine?.changePauseFor(const Duration(milliseconds: 2600));
      if (words.length > _partial.length) {
        // The first words of a sentence: a light tap, like Siri noticing.
        if (_partial.isEmpty) HapticFeedback.selectionClick();
        if (!_firstWordsLogged && _listenStartedAt != null) {
          _firstWordsLogged = true;
          VoiceDiagnostics.log('first_words', {
            'ms': DateTime.now().difference(_listenStartedAt!).inMilliseconds,
          });
        }
        _hear.forward(from: 0);
      }
      setState(() { _partial=words; _showWords(words); });
      return;
    }
    _sentence(alternatives);
  }

  /// The live partial last checked for a full entry, and its answer.
  String _quickChecked = '';

  void _livePartial(VoiceCaptureController controller, String words) {
    if (words == _partial) return;
    if (_partial.isEmpty) {
      HapticFeedback.selectionClick();
      if (!_firstWordsLogged && _listenStartedAt != null) {
        _firstWordsLogged = true;
        VoiceDiagnostics.log('first_words', {
          'ms': DateTime.now().difference(_listenStartedAt!).inMilliseconds,
          'live': true,
        });
      }
    }
    if (words.length > _partial.length) _hear.forward(from: 0);
    setState(() { _partial=words; _showWords(words); });
    // A full entry in the words so far (a sure cow and one amount): end
    // the sentence after a shorter pause. Anything else keeps the normal
    // pause, so people who stop to think are not cut off.
    if (controller.onDemand) return;
    if (words == _quickChecked || _phase == _VoicePhase.sleeping) return;
    _quickChecked = words;
    try {
      final c = parseVoiceCommand(
        voiceRewrite(words),
        cowNames(),
        aliases: cowNameAliases(),
      );
      final full = c.cowIsSure &&
          c.litres != null &&
          c.quantityOptions.isEmpty &&
          c.closeCows.length < 2 &&
          !c.invalidQuantity &&
          !c.sale &&
          !c.correction;
      if (full) controller.quickEnd();
    } catch (_) {}
  }

  /// One finished sentence: act on it once, then listen afresh.
  void _sentence(List<String> alternatives) {
    if (!mounted || !_foreground || !_running || _report || _speaking || alternatives.isEmpty) return;
    final words = alternatives.first.trim();
    if (words.isEmpty || words == _consumed) return;
    _hearing=false;
    _consumed = words;
    setState(() { _partial=''; _showWords(words,done:true); });
    final now = DateTime.now();
    if (words == _lastFinal &&
        now.difference(_lastFinalAt) < const Duration(seconds: 2)) {
      return;
    }
    _lastFinal = words;
    _lastFinalAt = now;
    _errorStreak = 0;
    // A fresh session for the next sentence: browsers would otherwise keep
    // adding new words to this one.
    _quietly(_cancelEar);
    _scheduleListen(const Duration(milliseconds: 200));
    VoiceDiagnostics.log('heard', {
      'text': words,
      'alternatives': alternatives.skip(1).take(4).toList(),
      'confidence': _lastConfidence,
      'phase': _phase.name,
    });
    _handle(alternatives);
  }

  /// Queues [say]: speaking stops the microphone (so VIMO never hears itself)
  /// and listening resumes when the voice ends.
  void _say(_Say say, {bool show = true}) {
    final text = _tamilReplies ? say.ta : say.en;
    VoiceDiagnostics.log('reply', {'text': say.en, 'phase': _phase.name});
    if (show) _line(_LineKind.vimo, text);
    final spoken = _tamilReplies
        ? (_tamilVoice ? say.ta : say.tanglish)
        : say.en;
    final language = _tamilReplies && _tamilVoice
        ? 'ta-IN'
        : (_locale.startsWith('hi') ? 'hi-IN' : 'en-IN');
    final epoch = _speechEpoch;
    _speech = _speech.then((_) async {
      if (!mounted || epoch != _speechEpoch) return;
      if (_tamilReplies && _tamilSpeaker == null) await _chooseSpeaker();
      if (!mounted || epoch != _speechEpoch || !_foreground) return;
      if (_v2) {
        await _replyV2(say);
        return;
      }
      final tamil = _tamilReplies && _tamilVoice;
      await _speakNow(tamil ? say.ta : spoken, tamil ? 'ta-IN' : language);
    });
  }

  Future<void> _replyV2(_Say say) async {
    if (!_running) {
      if (_finishAfterSpeech) { _finishAfterSpeech=false; _openReport(); }
      return;
    }
    final epoch = _speechEpoch;
    bool active() => mounted && _foreground && _running && !_report && epoch==_speechEpoch;
    _replyBusy=true;
    _restart?.cancel();
    try {
      await _cancelEar().timeout(const Duration(seconds:1));
      if (!active()) return;
      final line = _tamilReplies ? say.ta : say.en;
      Uint8List? clip;
      if (_tamilReplies && kIsWeb && _capture != null) {
        try { clip=await VoiceBank.read(line).timeout(const Duration(milliseconds:100)); }
        catch (_) { /* local cache unavailable */ }
      }
      if (!active()) return;
      void stop() { if (kIsWeb) { cancelWebVoice(); } else { _quietly(_tts.stop); } }
      var ok = false;
      if (clip!=null) {
        final wav=clip;
        ok=await _out.say(line,(start)=>webReply(line,'ta-IN','',wav,start,false),stop,audio:wav);
      }
      if (!ok && active()) {
        ok=await _out.say(line,(start)=>_out.system(_tts,line,_tamilReplies?'ta-IN':'en-IN',
            _tamilReplies?_tamilSpeaker:null,start),stop);
      }
      if (clip==null && active() && _tamilReplies && kIsWeb && _capture!=null) {
        unawaited(VoiceBank.fill(line));
      }
      if (!ok && active() && _tamilReplies && companionFlag('englishTanglish')) {
        ok=await _out.say(say.tanglish,(start)=>_out.system(_tts,say.tanglish,'en-IN',null,start),stop);
      }
      if (!ok && active() && !_noVoice) {
        if(line.endsWith('?')) UiSound.play(UiSoundKind.ask);
        _noVoice=true;
        _line(_LineKind.note,'குரல் கிடைக்கவில்லை — எழுத்தில் காட்டுகிறேன்');
      }
    } catch (_) {
      if (active()) _out.cancel();
    } finally {
      await Future<void>.delayed(const Duration(milliseconds:250));
      if (active()) {
        _replyBusy=false;
        if (_finishAfterSpeech) {
          _finishAfterSpeech=false;
          _openReport();
        } else {
          _scheduleListen(Duration.zero);
        }
      }
    }
  }

  Future<void> _speakNow(String text, String language) async {
    if (!mounted) return;
    if (!_running) {
      // The microphone is off (a permission or speech service problem):
      // nothing is spoken, but Finish must still open the report.
      if (_finishAfterSpeech) {
        _finishAfterSpeech = false;
        _openReport();
      }
      return;
    }
    final epoch = _speechEpoch;
    bool current() => mounted && _speechEpoch == epoch && _running && !_report;
    _restart?.cancel();
    setState(() {
      _speaking = true;
      _partial = '';
    });
    try {
      await _cancelEar().timeout(const Duration(seconds: 1));
    } catch (_) {}
    if (!current()) return;
    try {
      const setup = Duration(milliseconds: 750);
      await _tts.setLanguage(language).timeout(setup);
      if (language == 'ta-IN' && _tamilSpeaker != null) {
        try {
          await _tts.setVoice(_tamilSpeaker!).timeout(setup);
        } catch (_) {
          _tamilSpeaker = null;
        }
      }
      await _tts.setSpeechRate(kIsWeb ? .96 : .48).timeout(setup);
      if (!current()) return;
      if (!_foreground) throw StateError('Voice screen hidden');
      final limit = Duration(
        milliseconds: (1600 + text.length * 95).clamp(2200, 12000),
      );
      await _tts.speak(text).timeout(limit);
    } on TimeoutException {
      if (current()) _quietly(_tts.stop);
    } catch (error) {
      VoiceDiagnostics.log('tts_error', {
        'language': language,
        'error': '$error',
      });
    }
    await Future.delayed(const Duration(milliseconds: 220));
    if (!current()) return;
    setState(() => _speaking = false);
    if (_finishAfterSpeech) {
      _finishAfterSpeech = false;
      _openReport();
      return;
    }
    _scheduleListen(const Duration(milliseconds: 60));
  }

  // --- conversation --------------------------------------------------------------

  void _line(_LineKind kind, String text, {String? entryId}) {
    if (!mounted) return;
    setState(() => _lines.add(_Line(kind, text, entryId: entryId)));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: Motion.medium,
          curve: Motion.settle,
        );
      }
    });
  }

  String _name(String cow) => _tamilReplies ? tamilCowName(cow) : cow;

  // Raw meter changes include fans, wind and silence. Only real speech
  // boundaries or words should renew the foreground listening window.
  void _voiceActivity() {
    if (_running && _foreground && !_report && !_speaking && !_geminiBusy &&
        _phase != _VoicePhase.sleeping) {
      _armSleep();
    }
  }

  void _armSleep([Duration after = const Duration(seconds: 14)]) {
    _sleep?.cancel();
    // iPhone voice: walking to the next cow takes time, so wait longer,
    // then stop listening instead of sending every nearby sound to Gemini.
    _sleep = Timer(_capture != null ? after * 3 : after, () {
      if (_thinking || _geminiBusy || _speaking) {
        _armSleep();
        return;
      }
      if (_soft && _capture!=null) {
        if(!_softPause()) _armSleep(const Duration(seconds:2));
      } else {
        _goToSleep();
      }
    });
  }

  void _goToSleep() {
    if (!mounted || _report) return;
    if (_speaking) {
      _armSleep(const Duration(seconds: 4));
      return;
    }
    final pending = _pending;
    if (pending != null && (pending.cow != null || pending.litres != null)) {
      _line(
        _LineKind.note,
        bi(
          'Not confirmed, so nothing was added',
          'உறுதி செய்யாததால் சேர்க்கவில்லை',
        ),
      );
    }
    _pending = null;
    if (_capture != null && _running) {
      _pauseCapture('paused-idle');
      return;
    }
    if (_phase != _VoicePhase.sleeping) {
      UiSound.play(UiSoundKind.toggleOff);
      setState(() => _phase = _VoicePhase.sleeping);
    }
  }

  void _wake({bool silent = false}) {
    _sleep?.cancel();
    HapticFeedback.mediumImpact();
    setState(() {
      _phase = _VoicePhase.awake;
      _pending = null;
    });
    if (!silent) {
      UiSound.play(UiSoundKind.toggleOn);
      _say(const _Say('ம்ம்?', 'Hmm?', 'Hmm?'));
    }
    _armSleep();
  }

  bool _geminiBusy = false;

  /// Sentences in a row that were not about milk (iPhone voice). Each one
  /// costs a Gemini call, so after three VIMO AI stops listening.
  int _offTopic = 0;
  static const _offTopicLimit = 3;

  void _noteOffTopic() {
    if (_capture == null || !_running) return;
    _signal(VoiceEventKind.offTopic);
    _offTopic++;
    VoiceDiagnostics.log('off_topic', {'count': _offTopic});
    if (_offTopic >= _offTopicLimit && !_softPause()) _pauseCapture('paused-offtopic');
  }

  /// Stops the microphone so no more sentences go to Gemini; one tap on
  /// "Resume listening" starts again. Confirmed entries stay.
  void _pauseCapture(String need) {
    final controller = _capture?.controller;
    if (controller == null || !_running) return;
    VoiceDiagnostics.log('capture_paused', {'why': need});
    controller.stop(need);
    _onCaptureStopped(need);
    _offTopic = 0;
    UiSound.play(UiSoundKind.toggleOff);
  }

  /// Bumped on interruption, stop and new sessions: a Gemini answer that
  /// arrives for an older one is ignored.
  int _geminiGeneration = 0;

  /// Free Tier Gemini for one unclear milk sentence: sanitized and
  /// tokenized here, validated twice, and always confirmed by the owner.
  Future<void> _readMilkWithGemini(
    _VoiceBridge bridge,
    VoiceCommand command,
    List<String> cows,
    String? selectedSession,
  ) async {
    if (_geminiBusy) return;
    final aliases = cowNameAliases();
    final (request, skip) = buildMilkGeminiRequest(command.text, {
      for (final cow in cows) cow: aliases[cow] ?? const [],
    });
    if (request == null) {
      // Not sent: VIMO asks the owner itself.
      VoiceDiagnostics.log('gemini_skipped', {'reason': skip?.name});
      _stageMilkSuggestion(command, null, null, selectedSession);
      return;
    }
    _geminiBusy = true;
    final generation = ++_geminiGeneration;
    final captureGeneration = _capture?.controller.generation;
    bool current() =>
        mounted &&
        generation == _geminiGeneration &&
        !_report &&
        (captureGeneration == null ||
            _capture?.controller.isCurrent(captureGeneration) == true);
    _sleep?.cancel();
    _restart?.cancel();
    _quietly(_cancelEar);
    try {
      final result = await bridge.call('milk', {
        'geminiOptIn': true,
        'request': request.toJson(),
      });
      if (!current() || _pending != null) return;
      final reply = validateMilkGeminiReply(result['reply'], request, maxLitres: maxMilkLitres);
      _applyGeminiReading(reply, command, cows, selectedSession);
    } catch (error) {
      if (!current() || _pending != null) return;
      VoiceDiagnostics.log('gemini_unavailable', {'error': '$error'.replaceAll('Bad state: ', '')});
      // Quota, outage or billing doubt: no retry, VIMO asks itself.
      _stageMilkSuggestion(command, null, null, selectedSession);
    } finally {
      if (generation == _geminiGeneration) _geminiBusy = false;
      if (mounted && !_report && _running) {
        _scheduleListen();
        if (_pending == null) _armSleep();
      }
    }
  }

  /// Uses Gemini's milk reading (from the text call, or from the same call
  /// that wrote the words down). Gemini never saves: the owner confirms.
  void _applyGeminiReading(
    MilkGeminiReply? reply,
    VoiceCommand command,
    List<String> cows,
    String? selectedSession,
  ) {
    final aliases = cowNameAliases();
    VoiceDiagnostics.log('gemini_reply', {
      'valid': reply != null,
      'intent': reply?.intent,
      'entries': reply?.entries.length,
    });
    if (reply == null || reply.intent != 'milk_record' || reply.entries.length != 1) {
      // Unclear, not milk, or several cows: VIMO asks instead.
      if (reply?.intent == 'not_milk') {
        _notUnderstood(command);
      } else {
        _stageMilkSuggestion(command, null, null, selectedSession);
      }
      return;
    }
    _offTopic = 0;
    final entry = reply.entries.single;
    String? cow;
    for (final words in [entry.cow, entry.cowWords]) {
      if (cow != null || words == null) continue;
      if (cows.contains(words)) {
        cow = words;
        continue;
      }
      // Resolved here, against registered cows only.
      final local = parseVoiceCommand(words, cows, aliases: aliases);
      if (local.cowIsSure) cow = local.cow!.name;
    }
    if (cow != null && VoiceDriveState.conflicts.contains(cow.toLowerCase())) cow = null;
    final spoken = cow != null
        ? null
        : checkSpokenAnimal(
            text: command.text,
            cowWords: entry.cowWords ?? entry.cow,
            milkCows: cows,
            animals: ranchAnimalNames(),
          );
    _stageMilkSuggestion(
      command,
      cow,
      entry.litresChoices.isEmpty ? entry.litres : null,
      entry.session ?? selectedSession,
      choices: entry.litresChoices,
      spoken: spoken,
    );
  }

  /// The reading Gemini gave with the words of [heard] (iPhone voice).
  MilkGeminiReply? _heardReading(({Object? reading, List<String> names}) heard) {
    final names = {for (final n in heard.names) n: n};
    return validateMilkGeminiReply(
      heard.reading,
      MilkGeminiRequest('', names),
      maxLitres: maxMilkLitres,
    );
  }

  void _stageMilkSuggestion(
    VoiceCommand command,
    String? cow,
    double? litres,
    String? selectedSession, {
    List<double> choices = const [],
    SpokenAnimal? spoken,
  }) {
    if (_phase == _VoicePhase.sleeping) _wake(silent: true);
    _line(_LineKind.me, command.text);
    _merge(command, selectedSession);
    final pending = _pending!;
    pending.cow ??= cow;
    if (pending.cow == null && spoken != null) _applySpoken(pending, spoken);
    pending.litres ??= litres;
    if (pending.litres == null && choices.length > 1) {
      pending.quantities = choices;
    }
    pending.needsConfirmation = true;
    _evaluate();
    _armSleep();
  }

  void _handle(List<String> alternatives, {String? typedSession}) {
    if (_report || _geminiBusy) return;
    _heardCowWords = null;
    final pending = _pending;
    // When VIMO asked "Maina or Meena?", only those cows are possible.
    final cows =
        _phase == _VoicePhase.askCow &&
            pending != null &&
            pending.choices.length > 1
        ? pending.choices
        : cowNames();
    // The owner's own corrections come first (on-device learning).
    final typed = typedSession != null;
    final heard = [for (final a in alternatives) typed ? a : voiceRewrite(a)];
    final aliases = cowNameAliases();
    // "செவ்வாள", "first one", "ரெண்டாவது", "2": the answer to the question.
    if (_phase == _VoicePhase.askCow &&
        pending != null &&
        pending.choices.length > 1) {
      final pick = pickOfferedCow(
        heard.first,
        pending.choices,
        aliases: aliases,
      );
      // "வேண்டாம்" or "முடிஞ்சது" still drops or finishes.
      if (pick != null && !pick.command.cancel && !pick.command.finish) {
        VoiceDiagnostics.log('cow_choice', {
          'how': pick.how,
          'index': pick.index,
          'of': pending.choices.length,
        });
        if (typed) {
          _sleep?.cancel();
        } else {
          _armSleep();
        }
        _line(_LineKind.me, pick.command.text);
        _process(pick.command, selectedSession: typedSession);
        return;
      }
    }
    final command = bestVoiceCommand(heard, cows, aliases: aliases);
    if (pending == null &&
        (typed || _phase != _VoicePhase.sleeping || command.wake)) {
      final batch = parseMilkBatch(command.text, cows, aliases: aliases);
      if (batch != null) {
        _stageMilkBatch(batch, typedSession);
        return;
      }
    }
    final reading = readingFromCommand(command);
    VoiceDiagnostics.log('understood', {
      'input': command.text,
      'rewritten': heard.first != alternatives.first,
      'intent': reading.intent,
      'slots': reading.slots,
      'cow': command.cow?.name,
      'cowScore': command.cow?.score,
      'cowKey': command.cow == null ? null : phoneticKey(command.cow!.name),
      'heardKey': phoneticKey(command.text),
      'closeCows': command.closeCows,
      'phase': _phase.name,
      'pending': _pending == null
          ? null
          : {'cow': _pending!.cow, 'liters': _pending!.litres},
    });
    if (command.isEmpty && !command.wake) {
      if (!typed) _noteOffTopic();
      return;
    }

    // VIMO AI talks about milk entries only.
    final spoken = command.rest.join(' ');
    final full = understandVoice(
      spoken.isEmpty ? command.text : spoken,
      cows: cowNames(),
      aliases: aliases,
    );
    final eligibleForSuggestion = pending == null &&
        (typed || _phase == _VoicePhase.awake || command.wake) &&
        command.hasMilkUnit &&
        !command.sale &&
        !command.finish &&
        !command.cancel &&
        !command.correction &&
        !command.invalidQuantity &&
        command.quantityOptions.isEmpty &&
        command.closeCows.length < 2 &&
        (command.cow == null || command.litres == null) &&
        (full.intent == 'unknown' || full.intent == 'milk_record');
    // iPhone voice: Gemini already read this sentence while writing it down.
    final heardReading = typed ? null : GeminiSpeechToText.readingFor(alternatives.first);
    _heardCowWords = cowWordsOfReading(heardReading?.reading);
    if (eligibleForSuggestion && heardReading != null && heardReading.reading != null) {
      _applyGeminiReading(_heardReading(heardReading), command, cows, typedSession);
      return;
    }
    if (eligibleForSuggestion) {
      final suggestion = command.cow == null
          ? milkRecognitionModel().suggestCow(command.text)
          : null;
      if (suggestion != null) {
        _stageMilkSuggestion(command, suggestion, null, typedSession);
        return;
      }
      final bridge = _VoiceBridge.current;
      // Never a second Gemini call for a sentence Gemini already heard.
      if (bridge != null &&
          bridge.gemini &&
          _capture == null &&
          cows.isNotEmpty &&
          command.text.length <= 400) {
        unawaited(_readMilkWithGemini(bridge, command, cows, typedSession));
        return;
      }
    }
    if (typed) {
      if ((!const {
            'milk_record',
            'edit_last',
            'yes',
            'no',
            'delete_last',
          }.contains(full.intent)) ||
          (command.cow == null && pending == null && !command.hasMilkUnit)) {
        _notUnderstood(command);
        return;
      }
      if (_phase == _VoicePhase.sleeping) _wake(silent: true);
      _sleep?.cancel();
      _line(_LineKind.me, command.text);
      _process(command, selectedSession: typedSession);
      return;
    }
    if (_phase == _VoicePhase.sleeping) {
      if (!command.wake) return; // Not for VIMO: ordinary talk nearby.
      _line(_LineKind.me, command.text);
      final hasMore = command.hasEntryData || command.finish || command.cancel;
      _wake(silent: hasMore);
      if (hasMore) _process(command);
      return;
    }
    _line(_LineKind.me, command.text);
    _armSleep();
    _process(command);
  }

  void _process(VoiceCommand c, {String? selectedSession}) {
    // Progress on a milk entry (a bare "yes" with nothing asked is not).
    if (c.hasEntryData ||
        c.finish ||
        ((c.yes || c.no) && (_pending != null || _phase == _VoicePhase.confirmUndo))) {
      _offTopic = 0;
    }
    if (c.finish && !c.hasEntryData) {
      _finish();
      return;
    }
    if (c.sale && !c.cowIsSure) {
      _sayNotSale();
      return;
    }
    // A correction with nothing pending fixes the entry just saved.
    if (c.correction &&
        _pending == null &&
        (_phase == _VoicePhase.awake || _phase == _VoicePhase.sleeping) &&
        _correctLast(c)) {
      return;
    }
    switch (_phase) {
      case _VoicePhase.confirmAdd:
        if (c.hasEntryData) {
          _merge(c, selectedSession);
          _evaluate();
        } else if (c.yes) {
          _commit();
        } else if (c.no || c.cancel) {
          _pending = null;
          setState(() => _phase = _VoicePhase.awake);
          _say(
            const _Say(
              'சரி, சேர்க்கல. மறுபடியும் சொல்லுங்க.',
              'Sari, add pannala. Marubadiyum sollunga.',
              'Okay, not added. Please say it again.',
            ),
          );
        } else {
          _askConfirm();
        }
      case _VoicePhase.confirmUndo:
        if (c.yes) {
          _undo();
        } else if (c.hasEntryData) {
          setState(() => _phase = _VoicePhase.awake);
          _merge(c, selectedSession);
          _evaluate();
        } else {
          setState(() => _phase = _VoicePhase.awake);
          _say(
            const _Say(
              'சரி, அப்படியே இருக்கு.',
              'Sari, appadiye irukku.',
              'Okay, kept as it is.',
            ),
          );
        }
      case _VoicePhase.sleeping:
      case _VoicePhase.awake:
      case _VoicePhase.askCow:
      case _VoicePhase.askLitres:
        if (!c.hasEntryData) {
          if (!c.cancel && !c.no && !c.yes && _noteSpokenName(c)) return;
          if ((c.cancel || c.no) && _pending == null) {
            _askUndo();
          } else if ((c.cancel || c.no) && _pending != null) {
            _pending = null;
            setState(() => _phase = _VoicePhase.awake);
            _say(
              const _Say(
                'சரி, விட்டுட்டேன்.',
                'Sari, vittuten.',
                'Okay, dropped it.',
              ),
            );
          } else if (_phase == _VoicePhase.askCow) {
            _askCow();
          } else if (_phase == _VoicePhase.askLitres) {
            _askLitres();
          } else {
            _notUnderstood(c);
          }
          return;
        }
        _merge(c, selectedSession);
        _evaluate();
    }
    if (c.finish && c.hasEntryData) _finishAfterSpeech = true;
  }

  /// The name Gemini heard in the sentence being handled (iPhone voice).
  String? _heardCowWords;

  /// What the spoken name turned out to be, on the pending entry.
  void _applySpoken(_Pending pending, SpokenAnimal spoken) {
    pending.spoken = spoken;
    if (spoken.kind == SpokenAnimalKind.similarCow && spoken.name != null) {
      pending.cow = spoken.name;
      pending.cowSure = false;
      pending.needsConfirmation = true;
      pending.choices = spoken.choices.length > 1 ? spoken.choices : const [];
    }
  }

  /// A sentence with a name but no milk data ("Rani", or a name VIMO does
  /// not know): says what that name is. False when it is no name at all.
  bool _noteSpokenName(VoiceCommand c) {
    final text = c.text.trim();
    final oneName = text.isNotEmpty &&
        text.length <= 40 &&
        !RegExp(r'\d').hasMatch(text) &&
        text.split(RegExp(r'\s+')).length <= 3;
    final words = _heardCowWords ??
        (_phase == _VoicePhase.askCow && oneName ? text : null);
    final spoken = checkSpokenAnimal(
      text: text,
      cowWords: words,
      milkCows: cowNames(),
      animals: ranchAnimalNames(),
    );
    if (spoken == null) return false;
    _offTopic = 0;
    final pending = _pending ??= _Pending();
    pending.heard.add(c.text);
    _applySpoken(pending, spoken);
    _evaluate();
    return true;
  }

  void _merge(VoiceCommand c, String? selectedSession) {
    final pending = _pending ??= _Pending();
    final cow = c.cow;
    if (cow != null) {
      pending.cow = cow.name;
      pending.cowSure = c.cowIsSure;
      pending.needsConfirmation |= _phase == _VoicePhase.askCow;
      pending.choices = c.cowIsClear ? const [] : c.closeCows;
      pending.spoken = null;
    } else if (pending.cow == null && pending.spoken == null) {
      final spoken = checkSpokenAnimal(
        text: c.text,
        milkCows: cowNames(),
        animals: ranchAnimalNames(),
      );
      if (spoken != null && spoken.kind != SpokenAnimalKind.similarCow) {
        pending.spoken = spoken;
      }
    }
    if (c.quantityOptions.isNotEmpty || c.invalidQuantity) {
      pending.litres = null;
      pending.quantities = c.quantityOptions;
      pending.needsConfirmation = true;
    } else if (c.litres != null) {
      pending.litres = c.litres;
      pending.quantities = const [];
    }
    if (c.session != null) pending.session = c.session;
    pending.session ??= selectedSession;
    if (c.yesterday) pending.yesterday = true;
    pending.heard.add(c.text);
  }

  void _stageMilkBatch(List<VoiceCommand> commands, String? selectedSession) {
    if (commands.isEmpty) {
      if (_phase == _VoicePhase.sleeping) _wake(silent: true);
      _say(
        const _Say(
          'ஒவ்வொரு மாட்டின் பெயரையும் லிட்டரையும் தனித்தனியாகச் சொல்லுங்க.',
          'Ovvoru maadu perum litre-um thanithaniya sollunga.',
          'Please give one registered cow and quantity at a time.',
        ),
      );
      return;
    }
    final now = DateTime.now();
    final staged = [
      for (final (index, command) in commands.indexed)
        VoiceMilkEntry(
          id: '${deviceId()}-${now.microsecondsSinceEpoch}-$index',
          cow: command.cow!.name,
          litres: command.litres!,
          at: command.yesterday
              ? DateTime(now.year, now.month, now.day - 1, now.hour, now.minute)
              : now,
          heard: command.text,
          session: command.session ?? selectedSession,
          requiresSessionConfirmation: true,
        ),
    ];
    setState(() => _entries.addAll(staged));
    unawaited(_storeVoiceDraft(_entries));
    _openReport();
  }

  Future<void> _showTypedMilkCommand() async {
    _sleep?.cancel();
    var input = '';
    String? session = _pending?.session;
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AppleAlert(
          title: Text(bi('Type milk entry', 'பால் பதிவைத் தட்டச்சிடுங்கள்')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                autofocus: true,
                maxLength: 400,
                onChanged: (value) => update(() => input = value),
                decoration: InputDecoration(
                  hintText: bi(
                    '${exampleCowName()} 5 litres',
                    '${tamilCowName(exampleCowName())} அஞ்சு லிட்டர்',
                  ),
                ),
              ),
              Wrap(
                spacing: Space.s8,
                children: [
                  for (final option in ['Morning', 'Evening'])
                    ChoiceChip(
                      label: Text(ui(option)),
                      selected: session == option,
                      onSelected: (_) => update(() => session = option),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(ui('Cancel')),
            ),
            TextButton(
              onPressed: input.trim().isEmpty || session == null
                  ? null
                  : () => Navigator.pop(dialog, (input.trim(), session!)),
              child: Text(bi('Check entry', 'பதிவைச் சரிபார்')),
            ),
          ],
        ),
      ),
    );
    if (mounted && result != null) {
      _handle([result.$1], typedSession: result.$2);
    }
  }

  /// "நேற்று மாலை " when the sentence named the day or milking.
  _Say _when(_Pending p) {
    final ta = [
      if (p.yesterday) 'நேற்று',
      if (p.session == 'Morning') 'காலை',
      if (p.session == 'Evening') 'மாலை',
    ].join(' ');
    final en = [
      if (p.yesterday) 'yesterday',
      if (p.session == 'Morning') 'morning',
      if (p.session == 'Evening') 'evening',
    ].join(' ');
    final tg = [
      if (p.yesterday) 'nethu',
      if (p.session == 'Morning') 'kaalai',
      if (p.session == 'Evening') 'maalai',
    ].join(' ');
    return _Say(
      ta.isEmpty ? '' : '$ta ',
      tg.isEmpty ? '' : '$tg ',
      en.isEmpty ? '' : ' $en',
    );
  }

  /// Milk to a person is a sale: voice mode records milking only.
  void _sayNotSale() {
    _signal(VoiceEventKind.saleRejected);
    _pending = null;
    setState(() => _phase = _VoicePhase.awake);
    _say(
      const _Say(
        'இது பால் விற்பனை போல இருக்கு. இங்கே கறந்த பால் மட்டும் பதிவாகும். மாடு பெயரும் லிட்டரும் சொல்லுங்க.',
        'Idhu paal virpanai pola irukku. Inga karandha paal mattum. Maadu perum litre-um sollunga.',
        'That sounds like a milk sale. Voice mode records milking only. Say the cow and the litres.',
      ),
    );
  }

  /// "5 இல்லை 9 லிட்டர்" after an entry: change that entry's litres.
  bool _correctLast(VoiceCommand c) {
    final litres = c.litres;
    if (litres == null || _entries.isEmpty) return false;
    final cow = c.cow?.name;
    final target = cow == null
        ? _entries.last
        : _entries.lastWhere((e) => e.cow == cow, orElse: () => _entries.last);
    if (cow != null && target.cow != cow) return false;
    setState(() {
      target.litres = litres;
      _litreFields[target.id]?.text = _litreWord(litres);
      _phase = _VoicePhase.awake;
    });
    unawaited(_storeVoiceDraft(_entries));
    _signal(VoiceEventKind.entryCorrected);
    VoiceDiagnostics.log('entry_corrected', {
      'cow': target.cow,
      'liters': litres,
    });
    HapticFeedback.lightImpact();
    final n = _litreWord(litres);
    _say(
      _Say(
        'சரி, ${tamilDative(_name(target.cow))} $n லிட்டர் என்று மாற்றினேன்.',
        'Sari, ${target.cow}-ku $n litre-nu maathiten.',
        'Changed ${target.cow} to $n litres.',
      ),
    );
    _armSleep();
    return true;
  }

  void _evaluate() {
    final pending = _pending;
    if (pending == null) return;
    if (pending.cow == null) {
      _askCow();
      return;
    }
    if (pending.choices.length > 1 && !pending.cowSure) {
      setState(() => _phase = _VoicePhase.askCow);
      final key = pending.choices.join('\u0000');
      // Asked before, or names that sound the same ("செவ்வாள", "Chevala"):
      // by place, which the ear can tell apart.
      final keys = pending.choices.map(phoneticKey).toSet();
      final again =
          pending.askedChoices == key || keys.length < pending.choices.length;
      pending.askedChoices = key;
      _say(
        again
            ? _whichCowByPlace(pending.choices)
            : _whichCow(pending.choices),
      );
      return;
    }
    if (pending.litres == null) {
      _askLitres();
      return;
    }
    final already = _sessionTotal(pending.cow!);
    final big = pending.litres! > 30;
    if (pending.needsConfirmation ||
        !pending.cowSure ||
        big ||
        already > 0 ||
        isDryCow(pending.cow!)) {
      _askConfirm();
      return;
    }
    _commit();
  }

  /// "செவ்வாளா Chevalaவா?"
  _Say _whichCow(List<String> choices) {
    final names = choices.map(_name).toList();
    return _Say(
      '${names.map(tamilQuestion).join(' ')}?',
      '${choices.join(' illa ')}?',
      '${choices.join(' or ')}?',
    );
  }

  /// Asked again: the cows by place, so "first" or "1" is enough to answer.
  _Say _whichCowByPlace(List<String> choices) {
    const ta = ['முதல்', 'ரெண்டாவது', 'மூணாவது'];
    const en = ['First', 'second', 'third'];
    final n = choices.length.clamp(2, 3);
    final names = choices.map(_name).toList();
    return _Say(
      '${[for (int i = 0; i < n; i++) '${ta[i]} ${tamilQuestion(names[i])}'].join(', ')}? '
          '"முதல்" இல்ல "${ta[n - 1]}"னு சொல்லுங்க.',
      '${[for (int i = 0; i < n; i++) '${en[i]} ${choices[i]}-aa'].join(', ')}? '
          '"First" illa "${en[n - 1]}"-nu sollunga.',
      '${[for (int i = 0; i < n; i++) '${en[i]} ${choices[i]}'].join(', or ')}? '
          'Say "first" or "${en[n - 1]}".',
    );
  }

  double _sessionTotal(String cow) {
    double total = 0;
    for (final e in _entries) {
      if (e.cow == cow) total += e.litres;
    }
    return total;
  }

  void _askCow() {
    setState(() => _phase = _VoicePhase.askCow);
    final pending = _pending;
    final litres = pending?.litres;
    final spoken = pending?.spoken;
    // Said once: asking again is just "Which cow?".
    pending?.spoken = null;
    final n = litres == null ? null : _litreWord(litres);
    final ask = n == null
        ? const _Say('எந்த மாடு?', 'Endha maadu?', 'Which cow?')
        : _Say(
            '$n லிட்டர் எந்த மாட்டுக்கு?',
            '$n litre endha maatukku?',
            '$n litres for which cow?',
          );
    final why = spoken == null ? null : _whyNoMilk(spoken);
    _say(
      why == null
          ? ask
          : _Say('${why.ta} ${ask.ta}', '${why.tanglish} ${ask.tanglish}', '${why.en} ${ask.en}'),
    );
  }

  /// Why the named animal gets no milk entry, or null to just ask.
  _Say? _whyNoMilk(SpokenAnimal spoken) {
    final name = spoken.name ?? '';
    final ta = _name(name);
    switch (spoken.kind) {
      case SpokenAnimalKind.calf:
        return _Say(
          '$ta கன்னுக்குட்டி. கன்னுக்குட்டிக்கு இப்போ பால் பதிவு செய்ய முடியாது.',
          '$name kannukutti. Kannukuttikku ippo paal pathivu panna mudiyaadhu.',
          '$name is a calf. Milk can\'t be recorded for a calf.',
        );
      case SpokenAnimalKind.bull:
        return _Say(
          '$ta காளை. காளைக்கு பால் பதிவு இல்ல.',
          '$name kaalai. Kaalaikku paal pathivu illa.',
          '$name is a bull. Bulls have no milk entry.',
        );
      case SpokenAnimalKind.gone:
        return spoken.status == 'Sold'
            ? _Say(
                '$ta விற்ற மாடு. இப்போ நம்ம மாடுகள்ல இல்ல.',
                '$name vitha maadu. Ippo namma maadugal-la illa.',
                '$name was sold and is no longer in your herd.',
              )
            : _Say(
                '$ta இப்போ நம்ம மாடுகள்ல இல்ல.',
                '$name ippo namma maadugal-la illa.',
                '$name is no longer in your herd.',
              );
      case SpokenAnimalKind.unknown:
        final heard = spoken.heard ?? '';
        return _Say(
          '"$heard"-ன்னு ஒரு மாடு நம்ம லிஸ்ட்ல இல்ல.',
          '"$heard"-nu oru maadu namma list-la illa.',
          'There is no cow called "$heard" in your list.',
        );
      case SpokenAnimalKind.similarCow:
        return null;
    }
  }

  void _askLitres() {
    setState(() => _phase = _VoicePhase.askLitres);
    final cow = _pending?.cow ?? '';
    final options = _pending?.quantities.map(_litreWord).toList() ?? [];
    if (options.length > 1) {
      _say(
        _Say(
          '${tamilDative(_name(cow))} எத்தனை லிட்டர்? ${options.join('-ஆ அல்லது ')}-ஆ?',
          '$cow-ku ethana litre? ${options.join(' or ')}?',
          'How many litres for $cow? ${options.join(' or ')}?',
        ),
      );
      return;
    }
    _say(
      _Say(
        '${tamilDative(_name(cow))} எத்தனை லிட்டர்?',
        '$cow-ku ethana litre?',
        'How many litres for $cow?',
      ),
    );
  }

  void _askConfirm() {
    final pending = _pending;
    if (pending == null || pending.cow == null || pending.litres == null) {
      _evaluate();
      return;
    }
    setState(() => _phase = _VoicePhase.confirmAdd);
    final cow = pending.cow!;
    final n = _litreWord(pending.litres!);
    final already = _sessionTotal(cow);
    final recorded = milkRecordedFor(
      cow,
      milkSessionForTime(DateTime.now()),
      todayDate(),
    );
    if (already>0 || recorded>0) _signal(VoiceEventKind.duplicateWarned);
    if (already > 0) {
      final m = _litreWord(already);
      _say(
        _Say(
          '${tamilDative(_name(cow))} ஏற்கனவே $m லிட்டர் இருக்கு. இன்னும் $n லிட்டர் சேர்க்கவா?',
          '$cow-ku already $m litre irukku. Innum $n litre add pannava?',
          '$cow already has $m litres. Add $n more?',
        ),
      );
    } else if (recorded > 0 && pending.cowSure && pending.litres! <= 30) {
      final m = _litreWord(recorded);
      _say(
        _Say(
          'இந்த நேரத்துக்கு ${tamilDative(_name(cow))} $m லிட்டர் ஏற்கனவே பதிவாகியிருக்கு. $n லிட்டர் சேர்க்கவா?',
          '$cow-ku indha neram already $m litre irukku. $n litre add pannava?',
          '$cow already has $m litres this session. Add $n litres?',
        ),
      );
    } else {
      final dry = isDryCow(cow);
      final ask = !pending.cowSure
          ? _Say(
              '${tamilQuestion(_name(cow))}? ${tamilDative(_name(cow))} $n லிட்டர் சேர்க்கவா?',
              '$cow-aa? $cow-ku $n litre add pannava?',
              'Did you mean $cow? Add $n litres for $cow?',
            )
          : _Say(
              '${tamilDative(_name(cow))} $n லிட்டர். சேர்க்கவா?',
              '$cow-ku $n litre. Add pannava?',
              '$n litres for $cow. Shall I add it?',
            );
      _say(
        dry
            ? _Say(
                '${_name(cow)} கறவை நின்ற மாடுன்னு பதிவு இருக்கு. இருந்தாலும் ${ask.ta}',
                '$cow dry-nu pathivu irukku. Irundhaalum ${ask.tanglish}',
                '$cow is marked dry. ${ask.en}',
              )
            : ask,
      );
    }
  }

  void _commit() {
    final pending = _pending;
    if (pending == null || pending.cow == null || pending.litres == null) {
      return;
    }
    final now = DateTime.now();
    final entry = VoiceMilkEntry(
      id: '${deviceId()}-${now.microsecondsSinceEpoch}',
      cow: pending.cow!,
      litres: pending.litres!,
      at: pending.yesterday ? now.subtract(const Duration(days: 1)) : now,
      heard: pending.heard.join(' · '),
      session: pending.session,
      requiresSessionConfirmation: true,
    );
    final when = _when(pending);
    _pending = null;
    setState(() {
      _entries.add(entry);
      _phase = _VoicePhase.awake;
    });
    unawaited(_storeVoiceDraft(_entries));
    if (pending.needsConfirmation && pending.heard.isNotEmpty) {
      unawaited(rememberConfirmedMilkCow(
        pending.heard.first, entry.cow, entry.litres,
      ).catchError((Object _) {}));
    }
    HapticFeedback.lightImpact();
    if (!(MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      if (!_living) _celebrate.forward(from: 0);
    }
    _signal(VoiceEventKind.entryDrafted);
    if(_v2 && kIsWeb)_feedback(0);
    UiSound.play(DevicePerformance.fast ? UiSoundKind.success : UiSoundKind.calfBell);
    _line(_LineKind.entry, '', entryId: entry.id);
    VoiceDiagnostics.log('entry_added', {
      'cow': entry.cow,
      'liters': entry.litres,
      'session': entry.session,
      'heard': entry.heard,
    });
    final n = _litreWord(entry.litres);
    _say(
      _Say(
        '${when.ta}${tamilDative(_name(entry.cow))} $n லிட்டர் சேர்த்தேன்.',
        '${when.tanglish}${entry.cow}-ku $n litre add panniten.',
        'Added $n litres for ${entry.cow}${when.en}.',
      ),
      show: false,
    );
    _armSleep();
  }

  void _askUndo() {
    if (_entries.isEmpty) {
      _say(
        const _Say(
          'இன்னும் எதுவும் சேர்க்கல.',
          'Innum edhuvum add pannala.',
          'Nothing added yet.',
        ),
      );
      return;
    }
    final last = _entries.last;
    setState(() => _phase = _VoicePhase.confirmUndo);
    final n = _litreWord(last.litres);
    _say(
      _Say(
        'கடைசியா ${tamilDative(_name(last.cow))} $n லிட்டர். அதை நீக்கவா?',
        'Kadaisiya ${last.cow}-ku $n litre. Adha neekkava?',
        'Remove the last entry, $n litres for ${last.cow}?',
      ),
    );
  }

  void _undo() {
    if (_entries.isEmpty) return;
    final removed = _entries.removeLast();
    _signal(VoiceEventKind.entryUndone);
    if(_v2){UiSound.play(UiSoundKind.undo);_feedback(0);}
    VoiceDiagnostics.log('entry_removed', {
      'cow': removed.cow,
      'liters': removed.litres,
    });
    setState(() {
      _lines.removeWhere((l) => l.entryId == removed.id);
      _phase = _VoicePhase.awake;
    });
    unawaited(_storeVoiceDraft(_entries));
    _say(const _Say('நீக்கிட்டேன்.', 'Neekkiten.', 'Removed.'));
  }

  /// One of the owner's own cows, for examples ("Lakshmi 5 litres").
  String get _exampleCow => exampleCowName();

  void _notUnderstood(VoiceCommand c) {
    _noteOffTopic();
    if (c.yes) {
      _say(
        _Say(
          'மாடு பெயரும் லிட்டரும் சொல்லுங்க. உதாரணம்: ${_name(_exampleCow)} 5 லிட்டர்.',
          'Maadu perum litre-um sollunga. Udharanam: $_exampleCow 5 litre.',
          'Say the cow and the litres, like $_exampleCow 5 litres.',
        ),
      );
      return;
    }
    _say(
      _Say(
        'புரியல. மாடு பெயரும் லிட்டரும் சொல்லுங்க, உதாரணம் ${_name(_exampleCow)} 5 லிட்டர்.',
        'Puriyala. Maadu perum litre-um sollunga, udharanam $_exampleCow 5 litre.',
        'Sorry, I did not get that. Say the cow and the litres, like $_exampleCow 5 litres.',
      ),
    );
  }

  /// A sentence was heard but Gemini could not write it down this time
  /// (busy or slow). Still listening: ask again, without counting it as
  /// talk about something else.
  void _onMissed() {
    if (!mounted || !_running || _report) return;
    VoiceDiagnostics.log('asr_missed_reply', const {});
    _say(
      const _Say(
        'சரியா கேட்கல. இன்னொரு தடவை சொல்லுங்க.',
        'Sariya ketkala. Innoru thadava sollunga.',
        'I didn\'t catch that. Please say it again.',
      ),
    );
  }

  void _finish() {
    if (_report || _finishAfterSpeech) return;
    _sleep?.cancel();
    _pending = null;
    if (!_running || _micProblem != null) {
      // No voice to speak with: show the report straight away.
      _openReport();
      return;
    }
    final total = _entries.fold<double>(0, (s, e) => s + e.litres);
    final cows = _entries.map((e) => e.cow).toSet().length;
    if (_entries.isEmpty) {
      _say(
        const _Say(
          'எதுவும் பதிவாகல.',
          'Edhuvum padhivaagala.',
          'Nothing was recorded.',
        ),
      );
      _finishAfterSpeech = true;
      return;
    }
    final t = _litreWord(total);
    _say(
      _Say(
        'முடிஞ்சது. மொத்தம் $cows மாட்டுக்கு $t லிட்டர். சரிபார்த்து சேமிங்க.',
        'Mudinjadhu. Mottham $cows maatukku $t litre. Check panni save pannunga.',
        'Done. $t litres from $cows cows. Check and save.',
      ),
    );
    _finishAfterSpeech = true;
  }

  void _openReport() {
    _restart?.cancel();
    _sleep?.cancel();
    if (_capture != null) {
      _capture!.controller.stop('report');
      _onCaptureStopped('resume');
    } else {
      _quietly(_cancelEar);
    }
    UiSound.play(UiSoundKind.whoosh);
    setState(() {
      _report = true;
      _phase = _VoicePhase.sleeping;
      _partial = '';
    });
  }

  void _resumeListening() {
    setState(() => _report = false);
    if (_capture != null && _initialised) {
      _tapCapture();
      return;
    }
    if (!_initialised) {
      _start();
      return;
    }
    _running = true;
    _say(
      const _Say(
        'தொடர்கிறேன். ஹே விமோ சொல்லுங்க.',
        'Thodargiren. Hey Vimo sollunga.',
        'Listening again. Say Hey Vimo.',
      ),
    );
  }

  Future<void> _changeLocale() async {
    await _chooseSpeaker();
    if (!mounted) return;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.s20,
                0,
                Space.s20,
                Space.s8,
              ),
              child: AppText(
                bi('Listen in', 'கேட்கும் மொழி'),
                style: TextStyle(
                  fontSize: Gold.t16,
                  fontWeight: FontWeight.w700,
                  color: Ink.navy,
                ),
              ),
            ),
            if (_speakerNames.isNotEmpty)
              ListTile(
                leading: const Icon(CupertinoIcons.speaker_2_fill),
                title: Text(bi('Tamil voice', 'தமிழ் குரல்')),
                subtitle: Text(_tamilSpeaker?['name'] ?? ''),
                trailing: PopupMenuButton<String>(
                  tooltip: bi('Choose voice', 'குரலைத் தேர்ந்தெடுக்கவும்'),
                  onSelected: (name) async {
                    await setSetting(accountSetting('vimoTamilSpeaker'), name);
                    if (!mounted) return;
                    await _chooseSpeaker();
                    if (context.mounted) Navigator.of(context).pop();
                  },
                  itemBuilder: (_) => [
                    for (final name in _speakerNames)
                      PopupMenuItem(value: name, child: Text(name)),
                  ],
                ),
              ),
            for (final l in voiceLocales)
              ListTile(
                title: Text(l.label),
                trailing: l.id == _locale
                    ? Icon(CupertinoIcons.check_mark, color: Ink.tint)
                    : null,
                onTap: () => Navigator.of(context).pop(l.id),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.s20,
                Space.s4,
                Space.s20,
                Space.s16,
              ),
              child: AppText(
                bi(
                  'Tamil understands English words mixed in, like "Maina 5 litre add pannu".',
                  'தமிழில் English வார்த்தைகளும் புரியும்: "மைனா 5 litre add பண்ணு".',
                ),
                style: TextStyle(fontSize: 13, color: Ink.muted),
              ),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || chosen == _locale || !mounted) return;
    await setSetting(_voiceLocaleKey, chosen);
    if (!mounted) return;
    try {
      await _cancelEar();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _locale = chosen;
      _micError = null;
    });
    final capture = _capture;
    if (capture != null) {
      capture.controller.locale = chosen;
      if (!_running || !capture.controller.open) return;
      _scheduleListen();
      return;
    }
    if (!_running && _initialised) _running = true;
    _scheduleListen();
  }

  void _tapOrb() {
    if (kIsWeb && _v2 && _capture==null && !_replyBusy) {
      primeWebVoice(companionFlag('silentReplies',true),false);
    }
    if (_captureNeed != null && _capture != null) {
      if (!_captureNeed!.startsWith(CaptureEngineCodes.prefix) ||
          _captureNeed!.startsWith('paused-') ||
          const {
            'capture-denied',
            'capture-noFrames',
            'capture-muted',
            'capture-busy',
            'capture-timeout',
            'capture-other',
            'capture-offline',
          }.contains(_captureNeed)) {
        _tapCapture();
      }
      return;
    }
    if (_micProblem != null) {
      // A permission problem: ask again rather than only restarting.
      if (_micProblem == _MicProblem.speechService && !kIsWeb) {
        unawaited(openMicSettings());
      } else {
        unawaited(_retryMic());
      }
      return;
    }
    if (_micError != null) {
      setState(() => _micError = null);
      if (_initialised) {
        _running = true;
        _scheduleListen();
      } else {
        _start();
      }
      return;
    }
    if (_resting) {
      captureSoftSleep(false);_resting=false;_wake(silent:true);return;
    }
    if (_v2 && _replyBusy) {
      _speechEpoch++;
      _speech=Future.value();
      _out.cancel();
      _replyBusy=false;
      _finishAfterSpeech=false;
      _scheduleListen(Duration.zero);
      return;
    }
    if (_speaking) {
      _quietly(_tts.stop);
      return;
    }
    if (_phase == _VoicePhase.sleeping) {
      _wake();
    } else {
      _goToSleep();
    }
  }

  /// "Improve VIMO": the owner types what was really said; VIMO learns it
  /// on this phone at once (sentence and words, by sound).
  Future<void> _improve(String heard) async {
    final field = TextEditingController(text: heard);
    final meant = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: EdgeInsets.fromLTRB(
          Space.s20,
          0,
          Space.s20,
          Space.s20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppText(
              bi('Improve VIMO', 'VIMO-வை மேம்படுத்து'),
              style: TextStyle(
                fontSize: Gold.t16 + 1,
                fontWeight: FontWeight.w700,
                color: Ink.navy,
              ),
            ),
            const SizedBox(height: Space.s4),
            AppText(
              bi(
                'VIMO heard: "$heard". Type what you said; VIMO will understand it next time.',
                'VIMO கேட்டது: "$heard". நீங்கள் சொன்னதை எழுதுங்கள்; அடுத்த முறை VIMO புரிந்துகொள்ளும்.',
              ),
              style: TextStyle(fontSize: 13, color: Ink.muted),
            ),
            const SizedBox(height: Space.s12),
            TextField(
              controller: field,
              autofocus: true,
              decoration: fieldStyle(
                bi('What you said', 'நீங்கள் சொன்னது'),
                icon: CupertinoIcons.pencil,
              ),
              onSubmitted: (v) => Navigator.of(context).pop(v),
            ),
            const SizedBox(height: Space.s12),
            LiquidButton(
              label: bi('Teach VIMO', 'VIMO-க்குக் கற்றுக்கொடு'),
              icon: CupertinoIcons.lightbulb,
              onPressed: () => Navigator.of(context).pop(field.text),
            ),
          ],
        ),
      ),
    );
    field.dispose();
    final text = meant?.trim() ?? '';
    if (text.isEmpty || text == heard.trim()) return;
    await rememberVoiceCorrection(heard, text);
    if (mounted) {
      snack(
        context,
        bi('VIMO learned this', 'VIMO இதைக் கற்றுக்கொண்டது'),
        tone: SnackTone.success,
      );
    }
  }

  Future<bool> _confirmLeave() async {
    final leave = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text(bi('Leave without saving?', 'சேமிக்காமல் வெளியேறவா?')),
        content: Text(
          bi(
            'Your entries stay as a draft and come back next time.',
            'பதிவுகள் வரைவாக இருக்கும்; அடுத்த முறை திரும்ப வரும்.',
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(bi('Stay', 'இருக்கட்டும்')),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(bi('Leave', 'வெளியேறு')),
          ),
        ],
      ),
    );
    return leave == true;
  }

  Future<void> _save() async {
    if (_saving) return;
    for (final e in _entries) {
      final field = _litreFields[e.id];
      if (field != null) e.litres = toDouble(field.text);
    }
    final invalid = _entries.where(
      (e) => milkCowByName(e.cow) == null || !validMilkQuantity(e.litres),
    );
    if (invalid.isNotEmpty) {
      snack(
        context,
        bi(
          'Choose a registered cow and enter up to 99 litres per row.',
          'ஒவ்வொரு பதிவுக்கும் ஒரு மாட்டைத் தேர்ந்தெடுத்து 99 லிட்டர் வரை உள்ளிடுங்கள்.',
        ),
        tone: SnackTone.error,
      );
      return;
    }
    setState(() { _saving=true;_saveFailed=false; });
    try {
      final missing = _entries
          .where(
            (e) => e.requiresSessionConfirmation && e.sessionOverride == null,
          )
          .toList();
      if (missing.isNotEmpty) {
        final session = await _chooseMilkSession(context);
        if (!mounted) return;
        if (session == null) {
          setState(() => _saving = false);
          return;
        }
        for (final entry in missing) {
          entry.sessionOverride = session;
        }
      }
      final total = _entries.fold<double>(0, (s, e) => s + e.litres);
      final saved = List<VoiceMilkEntry>.of(_entries);
      final count = await saveVoiceMilkEntries(_entries);
      VoiceDiagnostics.log('saved', {'entries': count, 'liters': total});
      _entries.clear();
      // Only after the existing milk write succeeded: learn from it.
      _learnFromSaved(saved);
      if (!mounted) return;
      // Optional feedback must never turn a successful write into a retry.
      try {
        if(_v2 && count>0){UiSound.play(UiSoundKind.saved);_feedback(1);}
        if(_living && count>0) {
          final overlay=Overlay.maybeOf(context,rootOverlay:true);
          final tier=_tier;
          if(overlay!=null){
            final entry=OverlayEntry(builder:(_)=>Positioned(top:64,left:0,right:0,
              child:IgnorePointer(child:LivingRigRenderer(state:VoiceState.saved,tier:tier))));
            overlay.insert(entry);
            Timer(const Duration(milliseconds:2800),(){entry.remove();entry.dispose();});
          }
        }
      } catch (_) {
        VoiceDiagnostics.log('feedback_unavailable');
      }
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.of(context).pop();
      if (messenger != null) {
        snack(
          context,
          bi(
            'Saved $count entries · ${formatLitres(total)}',
            '$count பதிவுகள் சேமிக்கப்பட்டன · ${formatLitres(total)}',
          ),
          tone: SnackTone.success,
          messenger: messenger,
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() { _saving=false; _saveFailed=true; });
        if(_v2){UiSound.play(UiSoundKind.error);_feedback(2);}
        snack(
          context,
          bi(
            'Could not save. Please try again.',
            'சேமிக்க முடியவில்லை. மீண்டும் முயற்சிக்கவும்.',
          ),
          tone: SnackTone.error,
        );
      }
    }
  }

  /// One minimal verified example per saved voice entry, to Drive, when
  /// this person allowed learning. A Drive problem never affects saving.
  void _learnFromSaved(List<VoiceMilkEntry> saved) {
    if (!VoiceDriveState.textConsent) return;
    final uid = signedInUid;
    final ranch = ranchId();
    bool current() => signedInUid == uid && ranchId() == ranch && VoiceDriveState.textConsent;
    for (final e in saved) {
      final heard = e.heard.split(' · ').first.trim();
      if (heard.isEmpty) continue;
      final parsed = parseVoiceCommand(heard, cowNames(), aliases: cowNameAliases());
      if (parsed.sale) continue;
      final guess = parsed.cows.where((c) => c.name == e.cow).firstOrNull;
      final words = voiceTokens(heard);
      final spoken = guess == null
          ? ''
          : [for (final i in guess.tokens.toList()..sort()) if (i < words.length) words[i]].join(' ');
      final corrected = parsed.cow?.name != e.cow || parsed.litres != e.litres;
      // Heard by Gemini on iPhone: its audio is still in memory.
      final clip = GeminiSpeechToText.clipFor(heard, voiceRewrite);
      unawaited(sendVerifiedMilkExample(
        heard: heard,
        cowName: e.cow,
        cowSpoken: spoken,
        litres: e.litres,
        session: e.session,
        corrected: corrected,
        provenance: clip != null ? 'gemini' : 'vimo',
        stillCurrent: current,
      ));
      // Only sentences whose words already gave the confirmed cow and
      // litres: the words are then a trustworthy label for the audio.
      if (clip != null && !corrected && VoiceDriveState.voiceConsent) {
        unawaited(sendVerifiedVoiceSample(
          wav: clip,
          transcript: heard,
          cowName: e.cow,
          litres: e.litres,
          session: e.session,
          stillCurrent: current,
        ));
      }
    }
  }

  Future<String?> _chooseMilkSession(BuildContext context) =>
      showCupertinoDialog<String>(
        context: context,
        builder: (dialog) => CupertinoAlertDialog(
          title: Text(bi('Which milking session?', 'எந்த நேரப் பால் பதிவு?')),
          actions: [
            for (final option in ['Morning', 'Evening'])
              CupertinoDialogAction(
                key: ValueKey('milk-session-$option'),
                onPressed: () => Navigator.pop(dialog, option),
                child: Text(ui(option)),
              ),
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(dialog),
              child: Text(ui('Cancel')),
            ),
          ],
        ),
      );

  // --- build ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final locale = voiceLocales.firstWhere(
      (l) => l.id == _locale,
      orElse: () => voiceLocales.first,
    );
    return PopScope(
      canPop: _entries.isEmpty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (!_report) {
          _finish();
          return;
        }
        final navigator = Navigator.of(context);
        // The draft stays saved, so leaving loses nothing.
        if (await _confirmLeave() && mounted) navigator.pop();
      },
      child: Scaffold(
        backgroundColor: Ink.canvasTop,
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          title: AppText(
            _report
                ? bi('Voice milk report', 'குரல் பால் அறிக்கை')
                : bi('Voice milk', 'குரல் பால் பதிவு'),
          ),
          leading: const _BackButton(),
          actions: [
            if (!_report && canRecordEntries)
              IconButton(
                tooltip: bi('Type milk entry', 'பால் பதிவைத் தட்டச்சிடுங்கள்'),
                icon: const Icon(CupertinoIcons.keyboard),
                onPressed: _showTypedMilkCommand,
              ),
            if (!_report)
              Padding(
                padding: const EdgeInsets.only(right: Space.s12),
                child: Pressable(
                  radius: 22,
                  onTap: _changeLocale,
                  child: Container(
                    height: Space.s32 + Space.s4,
                    padding: const EdgeInsets.symmetric(horizontal: Space.s12),
                    decoration: ShapeDecoration(
                      shape: const StadiumBorder(),
                      color: Ink.surface.withValues(alpha: .74),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          CupertinoIcons.globe,
                          size: 16,
                          color: Ink.violetDeep,
                        ),
                        const SizedBox(width: Space.s4),
                        Text(
                          locale.short,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Ink.violetDeep,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
        body: Shell(
          child: AnimatedSwitcher(
            duration: Motion.medium,
            switchInCurve: Motion.settle,
            child: _report ? _reportView() : _liveView(),
          ),
        ),
      ),
    );
  }

  // --- live view -----------------------------------------------------------------

  String get _statusText {
    if (_resting) return 'மைக் தயார்';
    if (_micError != null) return _micError!;
    final capture = _capture?.controller;
    if (capture != null) {
      switch (capture.phase) {
        case CapturePhase.idle:
          return bi('Tap Start listening', '"கேட்கத் தொடங்கு" தட்டுங்கள்');
        case CapturePhase.connecting:
          return bi('Connecting to the microphone… Choose Allow if asked.', 'மைக்குடன் இணைகிறது… கேட்டால் "Allow" தேர்வு செய்யுங்கள்.');
        case CapturePhase.needsTap:
          return bi('Microphone ready. Tap once more to start.', 'மைக் தயார். தொடங்க இன்னும் ஒருமுறை தட்டுங்கள்.');
        case CapturePhase.processing:
          return bi('Understanding what you said…', 'நீங்கள் சொன்னதைப் புரிந்துகொள்கிறேன்…');
        case CapturePhase.interrupted:
          return _captureCall
              ? bi("You're in a call", 'நீங்கள் அழைப்பில் இருக்கிறீர்கள்')
              : bi('Voice paused — your microphone may be in use', 'குரல் பதிவு இடைநிறுத்தப்பட்டது — மைக் வேறு பயன்பாட்டில் இருக்கலாம்');
        case CapturePhase.stopped:
          return bi('Stopped', 'நிறுத்தப்பட்டது');
        default:
          break;
      }
    }
    if (!_initialised) {
      return bi('Starting the microphone…', 'மைக் தயாராகிறது…');
    }
    if (_speaking) return bi('VIMO is speaking…', 'VIMO பேசுகிறது…');
    if (_thinking) {
      return bi(
        'Understanding what you said…',
        'நீங்கள் சொன்னதைப் புரிந்துகொள்கிறேன்…',
      );
    }
    return switch (_phase) {
      _VoicePhase.sleeping => bi('Say "Hey Vimo"', '"ஹே விமோ" சொல்லுங்க'),
      _VoicePhase.awake => bi(
        'Listening… say cow and litres',
        'கேட்கிறேன்… மாடும் லிட்டரும் சொல்லுங்க',
      ),
      _VoicePhase.askCow => bi('Which cow?', 'எந்த மாடு?'),
      _VoicePhase.askLitres => bi('How many litres?', 'எத்தனை லிட்டர்?'),
      _VoicePhase.confirmAdd || _VoicePhase.confirmUndo => bi(
        'Say yes or no',
        '"ஆமா" அல்லது "வேண்டாம்" சொல்லுங்க',
      ),
    };
  }

  Widget _liveView() {
    final total = _entries.fold<double>(0, (s, e) => s + e.litres);
    final cows = _entries.map((e) => e.cow).toSet().length;
    return Column(
      key: const ValueKey('live'),
      children: [
        const SizedBox(height: Space.s12),
        if (_living) ...[
          LivingRigRenderer(state:_projected,tier:_tier,events:_events,meter:_level,lips:_out.lips,
            onTap:_tapOrb,height:MediaQuery.sizeOf(context).height<720?132:184),
          const Text('சோதனை ஓவியம்',style:TextStyle(fontSize:10)),
        ] else _VoiceOrb(
          animation: _breath,
          celebration: _celebrate,
          replay: _captureNeed != null && !_running,
          thinking: _thinking || _geminiBusy,
          hearing: _hear,
          phase: _phase,
          speaking: _speaking,
          listening: _listeningNow,
          error: _micError != null,
          level: _level,
          onTap: _tapOrb,
        ),
        if (_captureNeed==null && _micProblem==null)
          LiveTranscriptView(words:_caption,finalWords:_captionFinal,mode:_mode),
        if (_captureNeed!=null || _micProblem!=null)
          _ListeningBars(
          breath: _breath,
          hearing: _hear,
          active:
              _captureNeed == null && _micError == null &&
              (_speaking ||
                  _phase != _VoicePhase.sleeping ||
                  _partial.isNotEmpty),
          speaking: _speaking,
          level: _level,
        ),
        const SizedBox(height: Space.s8),
        if (_captureNeed != null)
          Flexible(
            flex: 3,
            child: SingleChildScrollView(
              child: _CaptureCard(
                need: _captureNeed!,
                call: _captureCall,
                onTap: _tapCapture,
                onType: canRecordEntries ? () => unawaited(_typeInstead()) : null,
              ),
            ),
          )
        else if (_micProblem != null)
          // The help card scrolls on small phones instead of overflowing.
          Flexible(
            child: SingleChildScrollView(
              child: _MicProblemCard(
                message: _micError ?? '',
                problem: _micProblem!,
                // A web page cannot open the phone's settings.
                canOpenSettings: !kIsWeb,
                onAllow: () => unawaited(_retryMic()),
                onSettings: () => unawaited(openMicSettings()),
                onType: canRecordEntries
                    ? () => unawaited(_typeInstead())
                    : null,
              ),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.s24),
            child: AnimatedSwitcher(
              duration: Motion.short,
              child: Text(
                _statusText,
                key: ValueKey(_statusText),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: _micError != null ? 15 : Gold.t16 + 1,
                  fontWeight: FontWeight.w700,
                  color: _micError != null ? Ink.redText : Ink.navy,
                ),
              ),
            ),
          ),
        if (_phase == _VoicePhase.askCow ||
            _phase == _VoicePhase.askLitres ||
            _phase == _VoicePhase.confirmAdd)
          _milkClarificationChoices(),
        Expanded(
          child: _captureNeed != null
              ? const SizedBox.shrink()
              : _lines.isEmpty
              ? _VoiceHelp(tamil: _tamilReplies)
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(
                    Space.s16,
                    Space.s8,
                    Space.s16,
                    Space.s16,
                  ),
                  itemCount: _lines.length,
                  itemBuilder: (context, i) => _lineView(_lines[i]),
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.s16,
            0,
            Space.s16,
            Space.s16,
          ),
          child: Glass(
            radius: Gold.r27,
            padding: const EdgeInsets.fromLTRB(
              Space.s20,
              Space.s12,
              Space.s12,
              Space.s12,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CountUpText(
                        value: total,
                        format: formatLitres,
                        style: TextStyle(
                          fontSize: Gold.t27,
                          height: 1.1,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.6,
                          color: Ink.deepPurple,
                        ),
                      ),
                      AppText(
                        bi(
                          '$cows cows · ${_entries.length} entries',
                          '$cows மாடு · ${_entries.length} பதிவு',
                        ),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Ink.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                ConstrainedBox(
                  // 89 × φ: wide enough for the Tamil label, never less.
                  constraints: const BoxConstraints(minWidth: 144),
                  child: LiquidButton(
                    label: bi('Finish', 'முடிஞ்சது'),
                    icon: CupertinoIcons.checkmark_alt,
                    height: Space.target + Space.s4,
                    onPressed: _finish,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Milking cows, those not yet recorded in this conversation first.
  List<String> _cowsToOffer() {
    final done = {for (final e in _entries) e.cow};
    final all = cowNames();
    return [...all.where((c) => !done.contains(c)), ...all.where(done.contains)];
  }

  Widget _milkClarificationChoices() {
    final pending = _pending;
    if (pending == null) return const SizedBox.shrink();
    if (_phase == _VoicePhase.confirmAdd) {
      return Wrap(
        spacing: Space.s8,
        children: [
          OutlinedButton(
            onPressed: () => setState(() {
              _pending = null;
              _phase = _VoicePhase.awake;
            }),
            child: Text(ui('Cancel')),
          ),
          FilledButton(
            onPressed: _commit,
            child: Text(bi('Confirm entry', 'பதிவை உறுதிசெய்')),
          ),
        ],
      );
    }
    final cows = _phase != _VoicePhase.askCow
        ? const <String>[]
        : pending.choices.isNotEmpty
        ? pending.choices
        : _cowsToOffer();
    final quantities = _phase == _VoicePhase.askLitres
        ? pending.quantities
        : const <double>[];
    if (cows.isEmpty && quantities.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: Space.s16),
      child: Row(
        children: [
          for (final (place, cow) in cows.indexed)
            Padding(
              padding: const EdgeInsets.only(right: Space.s8),
              child: ActionChip(
                // Numbered when VIMO offers a few: "1 · செவ்வாள".
                label: Text(
                  pending.choices.length > 1 && cows.length <= 3
                      ? '${place + 1} · ${_name(cow)}'
                      : _name(cow),
                ),
                onPressed: () {
                  // A tap on the name is as sure as it gets.
                  pending.cow = cow;
                  pending.cowSure = true;
                  pending.choices = const [];
                  pending.spoken = null;
                  _evaluate();
                },
              ),
            ),
          for (final litres in quantities)
            Padding(
              padding: const EdgeInsets.only(right: Space.s8),
              child: ActionChip(
                label: Text(formatLitres(litres)),
                onPressed: () {
                  pending.litres = litres;
                  pending.quantities = const [];
                  _evaluate();
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _lineView(_Line line) {
    switch (line.kind) {
      case _LineKind.note:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.s8),
          child: Text(
            line.text,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: Ink.muted,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      case _LineKind.me:
        // Tap what VIMO heard to teach it what was really said.
        return Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Semantics(
            button: true,
            hint: bi('Improve VIMO', 'VIMO-வை மேம்படுத்து'),
            child: GestureDetector(
              onTap: () => unawaited(_improve(line.text)),
              child: Container(
                margin: const EdgeInsets.only(top: Space.s8, left: Space.s48),
                padding: const EdgeInsets.fromLTRB(
                  Space.s16,
                  Space.s12,
                  Space.s12,
                  Space.s12,
                ),
                decoration: ShapeDecoration(
                  shape: const SquircleBorder(radius: Gold.r21),
                  color: Ink.tint,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        line.text,
                        style: const TextStyle(
                          fontSize: 16,
                          height: 1.3,
                          color: Colors.white,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: Space.s8),
                    Icon(
                      CupertinoIcons.pencil,
                      size: 14,
                      color: Colors.white.withValues(alpha: .7),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      case _LineKind.vimo:
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.only(top: Space.s8, right: Space.s48),
            child: Glass(
              radius: Gold.r21,
              elevation: .6,
              padding: const EdgeInsets.symmetric(
                horizontal: Space.s16,
                vertical: Space.s12,
              ),
              child: Text(
                line.text,
                style: TextStyle(
                  fontSize: 16,
                  height: 1.3,
                  color: Ink.navy,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        );
      case _LineKind.entry:
        final entry = _entries.where((e) => e.id == line.entryId).firstOrNull;
        if (entry == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: Space.s8, right: Space.s32),
          child: Glass(
            radius: Gold.r21,
            elevation: .6,
            padding: const EdgeInsets.all(Space.s12),
            child: Row(
              children: [
                Container(
                  width: Space.s40,
                  height: Space.s40,
                  decoration: ShapeDecoration(
                    shape: const SquircleBorder(radius: Gold.r13),
                    color: Ink.green.withValues(alpha: .14),
                  ),
                  child: Icon(
                    CupertinoIcons.checkmark_alt,
                    color: Ink.greenText,
                    size: 22,
                  ),
                ),
                const SizedBox(width: Space.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        localizedAnimalLabel(entry.cow),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Ink.navy,
                        ),
                      ),
                      Text(
                        '${bi('Added', 'சேர்க்கப்பட்டது')} · ${_clock(entry.at)}',
                        style: TextStyle(fontSize: 13, color: Ink.muted),
                      ),
                    ],
                  ),
                ),
                Text(
                  formatLitres(entry.litres),
                  style: TextStyle(
                    fontSize: Gold.t21,
                    fontWeight: FontWeight.w700,
                    color: Ink.deepPurple,
                  ),
                ),
              ],
            ),
          ),
        );
    }
  }

  // --- report --------------------------------------------------------------------

  TextEditingController _litreField(VoiceMilkEntry e) =>
      _litreFields.putIfAbsent(
        e.id,
        () => TextEditingController(text: _litreWord(e.litres)),
      );

  Widget _reportView() {
    for (final e in _entries) {
      final field = _litreFields[e.id];
      if (field != null) e.litres = toDouble(field.text);
    }
    final total = _entries.fold<double>(0, (s, e) => s + e.litres);
    final cowCount = _entries.map((e) => e.cow).toSet().length;
    final first = _entries.isEmpty ? null : _entries.first.at;
    final last = _entries.isEmpty ? null : _entries.last.at;
    final counts = <String, int>{};
    for (final e in _entries) {
      counts[e.cow] = (counts[e.cow] ?? 0) + 1;
    }
    return Column(
      key: const ValueKey('report'),
      children: [
        if (_living) LivingRigRenderer(height:96,tier:_tier,state:_saveFailed
          ?VoiceState.saveFailed:_saving?VoiceState.saving:VoiceState.report),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              Space.s16,
              Space.s56 + Space.s8,
              Space.s16,
              Space.s16,
            ),
            children: [
              Reveal(
                index: 0,
                child: Glass(
                  radius: Gold.r27,
                  padding: const EdgeInsets.all(Space.s20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            CupertinoIcons.waveform,
                            size: 16,
                            color: Ink.orange,
                          ),
                          const SizedBox(width: Space.s4),
                          Flexible(
                            child: AppText(
                              bi('Recorded by voice', 'குரல் மூலம் பதிவானது'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: Ink.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: Space.s4),
                      CountUpText(
                        value: total,
                        format: formatLitres,
                        style: TextStyle(
                          fontSize: 40,
                          height: 1.05,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -1.2,
                          color: Ink.deepPurple,
                        ),
                      ),
                      const SizedBox(height: Space.s8),
                      Wrap(
                        spacing: Space.s12,
                        runSpacing: Space.s4,
                        children: [
                          _ReportFact(
                            icon: CupertinoIcons.circle_grid_3x3_fill,
                            text: bi('$cowCount cows', '$cowCount மாடு'),
                          ),
                          _ReportFact(
                            icon: CupertinoIcons.list_bullet,
                            text: bi(
                              '${_entries.length} entries',
                              '${_entries.length} பதிவு',
                            ),
                          ),
                          if (first != null && last != null)
                            _ReportFact(
                              icon: CupertinoIcons.clock,
                              text: _clock(first) == _clock(last)
                                  ? _clock(first)
                                  : '${_clock(first)} – ${_clock(last)}',
                            ),
                          for (final session
                              in _entries.map((e) => e.session).toSet())
                            _ReportFact(
                              icon: session == 'Morning'
                                  ? CupertinoIcons.sun_max
                                  : CupertinoIcons.moon,
                              text: ui(session),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: Space.s16),
              if (_entries.isEmpty)
                const EmptyNote(
                  icon: CupertinoIcons.mic,
                  title: 'Nothing recorded',
                  message:
                      'Say "Hey Vimo" and a cow with litres, or add a row.',
                ),
              for (int i = 0; i < _entries.length; i++)
                Reveal(
                  index: 1 + i,
                  child: _reportRow(
                    i,
                    _entries[i],
                    (counts[_entries[i].cow] ?? 0) > 1,
                  ),
                ),
              const SizedBox(height: Space.s8),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: cowNames().isEmpty ? null : _addRow,
                  icon: Icon(CupertinoIcons.plus_circle_fill, color: Ink.tint),
                  label: AppText(
                    bi('Add a row', 'வரிசை சேர்'),
                    style: TextStyle(
                      color: Ink.tint,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.s16,
            0,
            Space.s16,
            Space.s16,
          ),
          child: Row(
            children: [
              Expanded(
                flex: 382,
                child: _SecondaryPill(
                  label: bi('Resume', 'தொடர்'),
                  icon: CupertinoIcons.mic_fill,
                  onTap: _saving ? null : _resumeListening,
                ),
              ),
              const SizedBox(width: Space.s12),
              // Golden split: the main action takes the larger part.
              Expanded(
                flex: 618,
                child: LiquidButton(
                  label: bi('Save all', 'சேமி'),
                  icon: CupertinoIcons.checkmark_alt,
                  busy: _saving,
                  height: Space.target + Space.s8,
                  onPressed: _entries.isEmpty ? null : _save,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _reportRow(int index, VoiceMilkEntry e, bool repeated) {
    final cows = cowNames();
    final field = _litreField(e);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s8),
      child: Glass(
        radius: Gold.r21,
        elevation: .7,
        padding: const EdgeInsets.fromLTRB(
          Space.s12,
          Space.s12,
          Space.s4,
          Space.s12,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: Space.s32,
                  height: Space.s32,
                  alignment: Alignment.center,
                  decoration: ShapeDecoration(
                    shape: const SquircleBorder(radius: Gold.r13),
                    color: Ink.violet.withValues(alpha: .12),
                  ),
                  child: Text(
                    '${index + 1}',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Ink.violetDeep,
                    ),
                  ),
                ),
                const SizedBox(width: Space.s8),
                Expanded(
                  child: PopupMenuButton<String>(
                    tooltip: bi('Change cow', 'மாட்டை மாற்று'),
                    initialValue: e.cow,
                    onSelected: (cow) => setState(() {
                      e.cow = cow;
                      unawaited(_storeVoiceDraft(_entries));
                    }),
                    itemBuilder: (context) => [
                      for (final c in cows)
                        PopupMenuItem(
                          value: c,
                          child: Text(localizedAnimalLabel(c)),
                        ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: Space.s8),
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              localizedAnimalLabel(e.cow),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: Ink.navy,
                              ),
                            ),
                          ),
                          const SizedBox(width: Space.s4),
                          Icon(
                            CupertinoIcons.chevron_down,
                            size: 14,
                            color: Ink.muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 89,
                  child: TextField(
                    controller: field,
                    textAlign: TextAlign.end,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) {
                      e.litres = toDouble(field.text);
                      unawaited(_storeVoiceDraft(_entries));
                      setState(() {});
                    },
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: Ink.deepPurple,
                    ),
                    decoration: fieldStyle('').copyWith(
                      suffixText: 'L',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: Space.s12,
                        vertical: Space.s12,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: bi('Remove', 'நீக்கு'),
                  onPressed: () => setState(() {
                    _entries.remove(e);
                    _litreFields.remove(e.id)?.dispose();
                    _lines.removeWhere((l) => l.entryId == e.id);
                    unawaited(_storeVoiceDraft(_entries));
                  }),
                  icon: Icon(
                    CupertinoIcons.trash,
                    size: 20,
                    color: Ink.redText,
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: Space.s40, right: Space.s8),
              child: Wrap(
                spacing: Space.s8,
                runSpacing: Space.s4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _chip(
                    icon: CupertinoIcons.clock,
                    label: [
                      if (_dayOf(e.at) != todayDate())
                        bi('Yesterday', 'நேற்று'),
                      _clock(e.at),
                    ].join(' · '),
                    onTap: () => _editTime(e),
                  ),
                  _chip(
                    icon: CupertinoIcons.time,
                    label:
                        e.requiresSessionConfirmation &&
                            e.sessionOverride == null
                        ? bi('Choose session', 'நேரத்தைத் தேர்வுசெய்')
                        : ui(e.session),
                    onTap: () async {
                      final session = await _chooseMilkSession(context);
                      if (!mounted || session == null) return;
                      setState(() {
                        e.sessionOverride = session;
                      });
                      unawaited(_storeVoiceDraft(_entries));
                    },
                  ),
                  if (repeated)
                    Text(
                      bi('Same cow twice', 'ஒரே மாடு இரு முறை'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Ink.amberText,
                      ),
                    ),
                  if (e.heard.isNotEmpty)
                    Text(
                      '“${e.heard}”',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontStyle: FontStyle.italic,
                        color: Ink.muted,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) => ActionChip(
    avatar: Icon(icon, size: 15, color: Ink.violetDeep),
    label: Text(label),
    labelStyle: TextStyle(
      color: Ink.violetDeep,
      fontWeight: FontWeight.w600,
      fontSize: 13,
    ),
    backgroundColor: Ink.lavender,
    side: BorderSide.none,
    shape: const StadiumBorder(),
    visualDensity: VisualDensity.compact,
    onPressed: onTap,
  );

  Future<void> _editTime(VoiceMilkEntry e) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(e.at),
    );
    if (picked == null || !mounted) return;
    setState(() {
      e.at = DateTime(
        e.at.year,
        e.at.month,
        e.at.day,
        picked.hour,
        picked.minute,
      );
    });
    unawaited(_storeVoiceDraft(_entries));
  }

  void _addRow() {
    final cows = cowNames();
    if (cows.isEmpty) return;
    final used = _entries.map((e) => e.cow).toSet();
    final now = DateTime.now();
    setState(() {
      _entries.add(
        VoiceMilkEntry(
          id: now.microsecondsSinceEpoch.toString(),
          cow: cows.firstWhere(
            (c) => !used.contains(c),
            orElse: () => cows.first,
          ),
          litres: 0,
          at: now,
          heard: '',
        ),
      );
    });
  }
}

String _dayOf(DateTime at) => '${at.year}-${two(at.month)}-${two(at.day)}';

String _clock(DateTime at) {
  final hour = at.hour % 12 == 0 ? 12 : at.hour % 12;
  return '$hour:${two(at.minute)} ${at.hour < 12 ? 'AM' : 'PM'}';
}

class _ReportFact extends StatelessWidget {
  final IconData icon;
  final String text;
  const _ReportFact({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 14, color: Ink.violet),
      const SizedBox(width: Space.s4),
      Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: Ink.body,
        ),
      ),
    ],
  );
}

class _SecondaryPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  const _SecondaryPill({required this.label, required this.icon, this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: Pressable(
      radius: 26,
      onTap: onTap,
      child: Container(
        height: Space.target + Space.s8,
        padding: const EdgeInsets.symmetric(horizontal: Space.s12),
        decoration: ShapeDecoration(
          shape: const StadiumBorder(),
          color: Ink.surface.withValues(alpha: .8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: Ink.tint),
            const SizedBox(width: Space.s4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Ink.tint,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// How to talk to VIMO, shown before the first sentence.
class _VoiceHelp extends StatelessWidget {
  final bool tamil;
  const _VoiceHelp({required this.tamil});

  @override
  Widget build(BuildContext context) {
    final steps = tamil
        ? const [
            ('1', '"ஹே விமோ"', 'VIMO "ம்ம்?" என்று கேட்கும்'),
            ('2', '"மைனா 5 லிட்டர்"', 'அல்லது "Maina add 5 litre"'),
            ('3', '"முடிஞ்சது"', 'அறிக்கை வரும்; திருத்தி சேமிக்கலாம்'),
          ]
        : const [
            ('1', '"Hey Vimo"', 'VIMO answers "Hmm?"'),
            ('2', '"Maina 5 litre"', 'or "add 5 litre for Maina"'),
            ('3', '"Finish"', 'see the report, edit, then save'),
          ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Space.s20,
        Space.s8,
        Space.s20,
        Space.s16,
      ),
      children: [
        Glass(
          radius: Gold.r27,
          padding: const EdgeInsets.all(Space.s16),
          child: Column(
            children: [
              for (final s in steps)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Space.s8),
                  child: Row(
                    children: [
                      Container(
                        width: Space.s32,
                        height: Space.s32,
                        alignment: Alignment.center,
                        decoration: ShapeDecoration(
                          shape: const CircleBorder(),
                          color: Ink.tint,
                        ),
                        child: Text(
                          s.$1,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: Space.s12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.$2,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: Ink.navy,
                              ),
                            ),
                            Text(
                              s.$3,
                              style: TextStyle(fontSize: 13, color: Ink.muted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: Space.s12),
        Text(
          tamil
              ? 'போனை சட்டைப் பையில் வைக்கலாம்; திரை அணையாது. "வேண்டாம்" அல்லது "cancel" சொன்னால் கடைசி பதிவை நீக்கலாம்.'
              : 'Keep the phone in your pocket; the screen stays on. Say "cancel" to remove the last entry.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: Ink.muted, height: 1.4),
        ),
      ],
    );
  }
}

/// Standing full-body performance. Listening and reply loops are separate
/// from the dance, so the voice recognizer never waits for a visual cue.
class _VoiceOrb extends StatefulWidget {
  final Animation<double> animation, hearing, celebration;
  final _VoicePhase phase;
  final bool speaking, listening, thinking, error, replay;
  final ValueListenable<double> level;
  final VoidCallback onTap;

  const _VoiceOrb({
    required this.animation,
    required this.hearing,
    required this.celebration,
    required this.phase,
    required this.speaking,
    required this.listening,
    required this.thinking,
    required this.error,
    required this.replay,
    required this.level,
    required this.onTap,
  });

  @override
  State<_VoiceOrb> createState() => _VoiceOrbState();
}

class _VoiceOrbState extends State<_VoiceOrb> with WidgetsBindingObserver {
  Timer? _end;
  AudioPlayer? _player;
  bool _dancing = true;
  bool _visible = true;
  int _generation = 0;
  bool get _canPlay => widget.replay && !widget.listening &&
      !widget.speaking && !widget.thinking && !widget.error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _arm();
    widget.celebration.addStatusListener(_reward);
  }

  void _arm() {
    _end?.cancel();
    _end = Timer(const Duration(milliseconds: 9600), () {
      if (mounted) setState(_stop);
    });
  }

  void _stop() {
    _dancing = false;
    _end?.cancel();
    final player = _player;
    _player = null;
    if (player != null) {
      unawaited(player.dispose().catchError((Object _) {}));
    }
  }

  void _reward(AnimationStatus status) {
    if (status == AnimationStatus.forward && mounted && _visible &&
        !(MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      _play(false);
    }
  }

  void _play(bool music) {
    _stop();
    setState(() {
      _generation++;
      _dancing = true;
    });
    _arm();
    if (music && _canPlay && UiSound.enabled && UiSound._holds.isEmpty) {
      HapticFeedback.selectionClick();
      final player = _player = AudioPlayer();
      unawaited(player.play(AssetSource('sounds/vimo_dance.mp3'),
          ctx: UiSound._context, volume: .70).catchError((Object _) {}));
    }
  }

  @override
  void didUpdateWidget(_VoiceOrb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.celebration != widget.celebration) {
      oldWidget.celebration.removeStatusListener(_reward);
      widget.celebration.addStatusListener(_reward);
    }
    if ((_player != null && !_canPlay) || widget.error ||
        (widget.speaking && !oldWidget.speaking) ||
        (widget.listening && !oldWidget.listening && !widget.celebration.isAnimating)) {
      _stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    setState(() {
      _visible = state == AppLifecycleState.resumed;
      if (!_visible) _stop();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.celebration.removeStatusListener(_reward);
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final awake = widget.phase != _VoicePhase.sleeping;
    final size = widget.error ? 98.0 :
        MediaQuery.sizeOf(context).height < 720 ? 132.0 : 184.0;
    final compact = DevicePerformance.fast;
    final reduced = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        !_visible || !TickerMode.of(context);
    final active = awake && widget.listening && !widget.thinking &&
        !widget.speaking && !widget.error;
    final tone = widget.error ? Ink.red : widget.speaking ? const Color(0xff507354)
        : active ? const Color(0xff7341b3) : Ink.deepPurple;
    final icon = widget.error ? CupertinoIcons.mic_slash_fill
        : widget.speaking ? CupertinoIcons.waveform
        : widget.thinking ? CupertinoIcons.ellipsis : CupertinoIcons.mic_fill;
    final motion = !reduced && !widget.error && !UiSound._testing;
    // After the dance, keep the standing nuzzle while waiting for a tap.
    // Let replies take priority over a previous celebration.
    final play = motion && _dancing && !widget.speaking;
    final still = Image.asset('assets/images/vimo_stand.webp',
        fit: BoxFit.contain, excludeFromSemantics: true,
        errorBuilder: (_, _, _) => Icon(icon, color: tone, size: 54));
    Widget clip(String name) => Image.asset('assets/images/vimo_$name.webp',
        key: ValueKey('$name-$_generation'), fit: BoxFit.contain,
        excludeFromSemantics: true, filterQuality: FilterQuality.low,
        errorBuilder: (_, _, _) => still);
    final width = size / .90;
    return SizedBox(
      width: width + 16,
      height: size + 12,
      child: Stack(alignment: Alignment.center, children: [
        Semantics(
          button: true,
          label: widget.speaking ? bi('Stop speaking', 'பேச்சை நிறுத்து')
              : active ? bi('Listening. Tap to stop', 'கேட்கிறேன். நிறுத்தத் தட்டுங்க')
              : bi('Talk to VIMO', 'VIMO-விடம் பேசுங்க'),
          child: GestureDetector(
            onTap: widget.onTap,
            behavior: HitTestBehavior.opaque,
            child: RepaintBoundary(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(size * .19),
                child: SizedBox(
                  width: width, height: size,
                  child: IgnorePointer(child: Stack(fit: StackFit.expand, children: [
                    still,
                    if (play)
                      if (compact) clip('lite')
                      else VimoDance(key: ValueKey(_generation), fallback: clip('lite'))
                    else if (motion && !compact && (active || widget.speaking || widget.thinking))
                      clip(widget.speaking ? 'talk' : 'listen'),
                    if (motion && !compact)
                      CustomPaint(painter: _VoiceSignals(widget.animation,
                          widget.hearing, widget.celebration, widget.level,
                          widget.thinking, active)),
                  ])),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          bottom: 0, right: 0,
          child: GestureDetector(
            onTap: widget.onTap,
            excludeFromSemantics: true,
            child: AnimatedContainer(
              duration: reduced ? Duration.zero : Motion.quick,
              width: 38, height: 38,
              decoration: BoxDecoration(
                color: tone, shape: BoxShape.circle,
                border: Border.all(width: 3, color: Ink.surface),
              ),
              child: Icon(icon, color: Colors.white, size: 18),
            ),
          ),
        ),
        if (motion && _canPlay)
          Positioned(
            left: 0, bottom: 0,
            child: IconButton.filled(
              tooltip: bi('Replay VIMO with sound', 'இசையுடன் மீண்டும் ஆடு'),
              icon: const Icon(Icons.music_note_rounded, size: 20),
              color: Ink.deepPurple,
              style: IconButton.styleFrom(backgroundColor: Ink.surface),
              onPressed: () => _play(true),
            ),
          ),
      ]),
    );
  }
}

/// The input pulse and celebration use the display clock, independent of
/// the decoder and the milk-entry UI.
class _VoiceSignals extends CustomPainter {
  final Animation<double> clock, hearing, celebration;
  final ValueListenable<double> level;
  final bool thinking, active;
  _VoiceSignals(this.clock, this.hearing, this.celebration,
      this.level, this.thinking, this.active)
      : super(repaint: Listenable.merge([clock, hearing, celebration, level]));

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = const Color(0xff9757cd);
    final t = clock.value * math.pi * 2;
    if (thinking) {
      for (int i = 0; i < 3; i++) {
        canvas.drawCircle(Offset(size.width * .70 + 9 * i,
            size.height * .24 + 2 * math.sin(t * 3 - i)), 2.7, p);
      }
    } else if (active) {
      final a = math.max(math.sin(math.pi * hearing.value),
          (level.value / 9).clamp(0.0, 1.0));
      p
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      for (var i = 0; i < 2; i++) {
        canvas.drawArc(Rect.fromCircle(center: Offset(
            size.width * .73, size.height * .43),
            radius: 10 + i * 4 + 4 * a), -2.25, 1.18, false, p);
      }
    }
    final u = celebration.value;
    if (u <= 0 || u >= 1) return;
    p.style = PaintingStyle.fill;
    for (int i = 0; i < 14; i++) {
      final theta = math.pi * i / 7;
      final o = Offset(size.width * .5, size.height * .53)
          + Offset.fromDirection(theta, size.height * (.17 + .34 * Motion.settle.transform(u)));
      p.color = [const Color(0xffec558a), const Color(0xffffb626),
          const Color(0xff9862ed)][i % 3];
      canvas.drawCircle(o, 2.9 * math.sin(math.pi * u), p);
    }
  }

  @override
  bool shouldRepaint(_VoiceSignals old) =>
      old.thinking != thinking || old.active != active || old.clock != clock ||
      old.level != level || old.hearing != hearing || old.celebration != celebration;
}

/// Five bars under the orb that dance while VIMO hears or speaks, and rest
/// as dots while it waits for "Hey Vimo".
class _ListeningBars extends StatelessWidget {
  final Animation<double> breath;
  final Animation<double> hearing;
  final bool active;
  final bool speaking;
  final ValueListenable<double> level;

  const _ListeningBars({
    required this.breath,
    required this.hearing,
    required this.active,
    required this.speaking,
    required this.level,
  });

  @override
  Widget build(BuildContext context) {
    final color = speaking ? const Color(0xff43815d) : Ink.violet;
    if (MediaQuery.disableAnimationsOf(context) || DevicePerformance.fast) {
      return SizedBox(height: Space.s24, child: Center(
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : Motion.quick,
          height: 4, width: active ? 52 : 20,
          decoration: ShapeDecoration(shape: const StadiumBorder(),
              color: active ? color : Ink.faint),
        ),
      ));
    }
    return ExcludeSemantics(
      child: SizedBox(
        height: Space.s24,
        child: AnimatedBuilder(
          animation: Listenable.merge([breath, hearing, level]),
          builder: (context, _) {
            final voice = ((level.value + 2) / 12).clamp(0.0, 1.0);
            final beat = hearing.status == AnimationStatus.forward
                ? math.sin(math.pi * hearing.value)
                : 0.0;
            final energy = speaking ? .55 : math.max(voice, beat);
            return Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (int i = 0; i < 5; i++) ...[
                  if (i > 0) const SizedBox(width: Space.s4),
                  Container(
                    width: Space.s4,
                    height: active
                        ? Space.s4 +
                              Space.s20 *
                                  (.25 +
                                          .75 *
                                              energy *
                                              (.5 +
                                                  .5 *
                                                      math.sin(
                                                        breath.value *
                                                                math.pi *
                                                                6 +
                                                            i * Gold.goldenAngle,
                                                      )))
                                      .clamp(0.0, 1.0)
                        : Space.s4,
                    decoration: ShapeDecoration(
                      shape: const StadiumBorder(),
                      color: active ? color : Ink.faint.withValues(alpha: .5),
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Why the microphone cannot be used.
enum _MicProblem {
  /// Not allowed yet; asking again shows the pop-up.
  denied,

  /// Refused for good on the phone: only Settings can allow it.
  blocked,

  /// Blocked by the browser for this site.
  browserBlocked,

  /// VIMO may use the microphone, the phone's speech service may not.
  speechService,

  /// No microphone access here at all.
  unsupported,
}

/// The red card under the orb with the fix for a permission problem.
class _MicProblemCard extends StatelessWidget {
  final String message;
  final _MicProblem problem;
  final VoidCallback onAllow;
  final VoidCallback onSettings;
  final VoidCallback? onType;
  final bool canOpenSettings;

  const _MicProblemCard({
    required this.message,
    required this.problem,
    required this.onAllow,
    required this.onSettings,
    this.onType,
    this.canOpenSettings = true,
  });

  @override
  Widget build(BuildContext context) {
    final settingsHelp =
        problem == _MicProblem.blocked || problem == _MicProblem.speechService;
    final canOpenSettings = this.canOpenSettings && settingsHelp;
    // Where Settings cannot be opened from here, "Try again" leads.
    final canAsk =
        problem == _MicProblem.denied ||
        problem == _MicProblem.browserBlocked ||
        (settingsHelp && !canOpenSettings);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.s16),
      child: Glass(
        radius: Gold.r21,
        tint: Ink.red.withValues(alpha: .06),
        padding: const EdgeInsets.all(Space.s16),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  CupertinoIcons.mic_slash_fill,
                  size: 20,
                  color: Ink.redText,
                ),
                const SizedBox(width: Space.s8),
                Expanded(
                  child: Text(
                    message,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                      color: Ink.navy,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.s12),
            Row(
              children: [
                if (canAsk)
                  Expanded(
                    child: LiquidButton(
                      label: problem != _MicProblem.denied
                          ? bi('Try again', 'மீண்டும் முயற்சி')
                          : bi('Allow microphone', 'அனுமதி கொடு'),
                      icon: CupertinoIcons.mic_fill,
                      height: Space.target,
                      onPressed: onAllow,
                    ),
                  ),
                if (canAsk && canOpenSettings) const SizedBox(width: Space.s8),
                if (canOpenSettings)
                  Expanded(
                    child: LiquidButton(
                      label: bi('Open Settings', 'Settings திற'),
                      icon: CupertinoIcons.settings,
                      height: Space.target,
                      onPressed: onSettings,
                    ),
                  ),
                if (canOpenSettings) ...[
                  const SizedBox(width: Space.s8),
                  Expanded(
                    child: _SecondaryPill(
                      label: bi('Try again', 'மீண்டும் முயற்சி'),
                      icon: CupertinoIcons.arrow_clockwise,
                      onTap: onAllow,
                    ),
                  ),
                ],
              ],
            ),
            if (onType != null) ...[
              const SizedBox(height: Space.s8),
              _SecondaryPill(
                label: bi('Type instead', 'கையால் பதிவு செய்'),
                icon: CupertinoIcons.keyboard,
                onTap: onType,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// What the owner can do now on the capture path: start, resume after an
/// interruption, Safari's extra tap, or why voice cannot run (with Manual
/// Entry always one tap away).
class _CaptureCard extends StatelessWidget {
  final String need;
  final bool call;
  final VoidCallback onTap;
  final VoidCallback? onType;
  const _CaptureCard({
    required this.need,
    required this.call,
    required this.onTap,
    required this.onType,
  });

  static (String, String, String?, IconData) _text(String need, bool call) => switch (need) {
    'start' => (
      bi('Voice milk entry', 'குரல் பால் பதிவு'),
      bi('Tap Start listening and say the cow and litres, e.g. "${exampleCowName()} 5 litres". If the iPhone asks, choose Allow.',
          'கேட்கத் தொடங்கு தட்டி மாடும் லிட்டரும் சொல்லுங்கள், உ.தா. "${tamilCowName(exampleCowName())} அஞ்சு லிட்டர்". iPhone கேட்டால் Allow தேர்வு செய்யுங்கள்.'),
      bi('Start listening', 'கேட்கத் தொடங்கு'),
      CupertinoIcons.mic_fill,
    ),
    'resume' => (
      call ? bi("You're in a call", 'நீங்கள் அழைப்பில் இருக்கிறீர்கள்')
           : bi('Voice paused — your microphone may be in use', 'குரல் பதிவு இடைநிறுத்தப்பட்டது — மைக் வேறு பயன்பாட்டில் இருக்கலாம்'),
      bi('Nothing was recorded or saved from that moment. Entries you already confirmed are kept. When you are ready, tap Resume listening.',
          'அந்த நேரத்தில் எதுவும் பதிவாகவோ சேமிக்கப்படவோ இல்லை. நீங்கள் உறுதிசெய்த பதிவுகள் அப்படியே உள்ளன. தயாரானதும் "மீண்டும் கேள்" தட்டுங்கள்.'),
      bi('Resume listening', 'மீண்டும் கேள்'),
      CupertinoIcons.pause_circle_fill,
    ),
    'paused-offtopic' => (
      bi('VIMO AI stopped listening', 'VIMO AI கேட்பதை நிறுத்தியது'),
      bi('It heard talk that was not a milk entry, so it stopped to save your free Gemini limit. Tap Resume listening and say the cow and litres.',
          'பால் பதிவு அல்லாத பேச்சு கேட்டதால், உங்கள் இலவச Gemini வரம்பைக் காக்க நிறுத்தியது. "மீண்டும் கேள்" தட்டி மாடும் லிட்டரும் சொல்லுங்கள்.'),
      bi('Resume listening', 'மீண்டும் கேள்'),
      CupertinoIcons.pause_circle_fill,
    ),
    'paused-idle' => (
      bi('VIMO AI is resting', 'VIMO AI ஓய்வில் உள்ளது'),
      bi('No milk entry for a while, so it stopped listening. Entries you confirmed are kept. Tap Resume listening for the next cow.',
          'சிறிது நேரம் பால் பதிவு இல்லாததால் கேட்பதை நிறுத்தியது. உறுதிசெய்த பதிவுகள் அப்படியே உள்ளன. அடுத்த மாட்டுக்கு "மீண்டும் கேள்" தட்டுங்கள்.'),
      bi('Resume listening', 'மீண்டும் கேள்'),
      CupertinoIcons.moon_fill,
    ),
    'tap' => (
      bi('One more tap', 'இன்னும் ஒரு தட்டு'),
      bi('The microphone is allowed. Safari needs one more tap to start sound.', 'மைக் அனுமதி உள்ளது. ஒலியைத் தொடங்க Safari-க்கு இன்னும் ஒரு தட்டு தேவை.'),
      bi('Tap to start listening', 'கேட்கத் தொடங்கத் தட்டுங்கள்'),
      CupertinoIcons.hand_point_right_fill,
    ),
    'capture-denied' => (
      bi('Microphone not allowed', 'மைக் அனுமதி இல்லை'),
      bi('Tap Try again and choose Allow.', '"மீண்டும் முயற்சி" தட்டி Allow தேர்வு செய்யுங்கள்.'),
      bi('Try again', 'மீண்டும் முயற்சி'),
      CupertinoIcons.mic_slash_fill,
    ),
    'capture-blocked' => (
      bi('Microphone blocked for this site', 'இந்தத் தளத்துக்கு மைக் தடுக்கப்பட்டுள்ளது'),
      bi('Safari: tap the page menu (aA or ⋯) next to the address → Website Settings → Microphone → Allow, then reload. Home Screen app and all sites: iPhone Settings → Apps → Safari → Microphone → Ask or Allow, then reopen VIMO.',
          'Safari: முகவரிக்கு அருகில் உள்ள page menu (aA அல்லது ⋯) → Website Settings → Microphone → Allow, பிறகு reload. Home Screen app மற்றும் எல்லாத் தளங்களுக்கும்: iPhone Settings → Apps → Safari → Microphone → Ask அல்லது Allow, பிறகு VIMO-வை மீண்டும் திறங்கள்.'),
      null,
      CupertinoIcons.lock_fill,
    ),
    'capture-busy' => (
      bi('Microphone busy', 'மைக் வேறு பயன்பாட்டில் உள்ளது'),
      bi('Another app or a call is using the microphone. Finish it, then tap Try again.', 'வேறு app அல்லது அழைப்பு மைக்கைப் பயன்படுத்துகிறது. அதை முடித்து "மீண்டும் முயற்சி" தட்டுங்கள்.'),
      bi('Try again', 'மீண்டும் முயற்சி'),
      CupertinoIcons.phone_fill,
    ),
    'capture-noFrames' || 'capture-muted' => (
      bi('No sound from the microphone', 'மைக்கிலிருந்து ஒலி வரவில்லை'),
      bi('The microphone opened but sent no sound. Check that no call or other app is using it, then tap Try again.', 'மைக் திறந்தது, ஆனால் ஒலி வரவில்லை. அழைப்போ வேறு app-ஓ பயன்படுத்தவில்லை என்பதை உறுதிசெய்து "மீண்டும் முயற்சி" தட்டுங்கள்.'),
      bi('Try again', 'மீண்டும் முயற்சி'),
      CupertinoIcons.waveform,
    ),
    'capture-recognitionUnavailable' => (
      bi('Voice recognition is not set up yet', 'குரல் அறிதல் இன்னும் அமைக்கப்படவில்லை'),
      bi('To use voice on iPhone, open Settings → VIMO Voice and turn on "VIMO AI for my voice". Until then, please use Manual Entry.', 'iPhone-இல் குரலைப் பயன்படுத்த Settings → VIMO குரல் திறந்து "என் குரலுக்கு VIMO AI" இயக்குங்கள். அதுவரை கையால் பதிவு செய்யுங்கள்.'),
      null,
      CupertinoIcons.info_circle_fill,
    ),
    'capture-offline' => (
      bi('No internet for voice', 'குரலுக்கு இணையம் இல்லை'),
      bi('Voice needs the internet. Manual Entry works now.', 'குரலுக்கு இணையம் தேவை. கையால் பதிவு இப்போதே வேலை செய்யும்.'),
      bi('Try again', 'மீண்டும் முயற்சி'),
      CupertinoIcons.wifi_slash,
    ),
    'capture-quota' => (
      bi('Voice limit reached for today', 'இன்றைய குரல் வரம்பு முடிந்தது'),
      bi('The free voice service is used up for now. Please use Manual Entry.', 'இன்றைய இலவச AI அளவு முடிந்தது. கையால பதிவு பண்ணலாம்.'),
      null,
      CupertinoIcons.hourglass,
    ),
    'capture-unsupported' => (
      bi('Voice is not available here', 'இங்கே குரல் கிடைக்காது'),
      bi('This browser cannot use the microphone for VIMO. Please use Manual Entry.', 'இந்த browser-இல் VIMO-க்கு மைக் பயன்படுத்த முடியாது. கையால் பதிவு செய்யுங்கள்.'),
      null,
      CupertinoIcons.nosign,
    ),
    _ => (
      bi('Voice stopped', 'குரல் நின்றது'),
      bi('Something went wrong with the microphone. Tap Try again, or use Manual Entry.', 'மைக்கில் ஏதோ சிக்கல். "மீண்டும் முயற்சி" தட்டுங்கள், அல்லது கையால் பதிவு செய்யுங்கள்.'),
      bi('Try again', 'மீண்டும் முயற்சி'),
      CupertinoIcons.exclamationmark_circle_fill,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final (title, body, action, icon) = _text(need, call);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.s16),
      child: Glass(
        radius: Gold.r21,
        tint: Ink.violet.withValues(alpha: .06),
        padding: const EdgeInsets.all(Space.s16),
        child: Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 22, color: Ink.violetDeep),
                  const SizedBox(width: Space.s8),
                  Expanded(
                    child: AppText(
                      title,
                      style: TextStyle(fontSize: Gold.t16 + 1, fontWeight: FontWeight.w700, color: Ink.navy),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Space.s8),
              AppText(body, style: TextStyle(fontSize: 14, height: 1.4, color: Ink.body)),
              const SizedBox(height: Space.s12),
              if (action != null)
                LiquidButton(
                  key: const ValueKey('capture-action'),
                  label: action,
                  icon: icon,
                  height: Space.target,
                  onPressed: onTap,
                ),
              if (onType != null) ...[
                const SizedBox(height: Space.s8),
                OutlinedButton.icon(
                  key: const ValueKey('capture-manual'),
                  onPressed: onType,
                  icon: const Icon(CupertinoIcons.pencil),
                  label: Text(bi('Manual Entry', 'கையால் பதிவு')),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(Space.target),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
