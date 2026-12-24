part of 'main.dart';

// =============================================================================
//  VIMO's private Google Drive bridge (tools/voice_bridge/Code.gs, v2).
//
//  * No shared access code: every call carries the signed-in person's
//    Firebase ID token and ranch ID; the bridge verifies the token with
//    Google and checks ranch membership through Firestore rules.
//  * The bridge address is configuration, not a secret. It comes from the
//    build (--dart-define=VIMO_BRIDGE_URL) or is entered once by the owner.
//  * Nothing VIMO learns is kept on the phone: consent, aliases and the
//    provider status live in memory for the session and in Drive.
// =============================================================================

/// Legacy local scope (old Hive lesson keys only).
String _voiceScope() {
  final uid = signedInUid;
  final ranch = ranchId();
  if (uid.isEmpty || ranch.isEmpty) return '';
  return sha256.convert(utf8.encode('$uid/$ranch')).toString();
}

String _voicePrefix(String scope) => scope.isEmpty ? '' : '$scope/lesson/';
String _bridgeKey(String scope) => '$scope/drive-bridge';
const _bridgeUrlSetting = 'voiceBridgeUrl';
const vimoBridgeUrl = String.fromEnvironment('VIMO_BRIDGE_URL');

Uri? _bridgeUrl(String input) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'script.google.com' ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      !RegExp(r'^/macros/s/[A-Za-z0-9_-]+/exec$').hasMatch(uri.path)) {
    return null;
  }
  return uri;
}

Future<String?> _firebaseIdToken() async {
  try {
    return await FirebaseAuth.instance.currentUser?.getIdToken();
  } catch (_) {
    return null;
  }
}

/// What this session knows from Drive (memory only).
class VoiceDriveState {
  VoiceDriveState._();
  static bool connected = false;
  static bool textConsent = false;
  static bool voiceConsent = false;
  static bool geminiOptIn = false;

  /// This person chose "Let Gemini hear my voice" (iPhone voice entry).
  static bool geminiVoiceOptIn = false;
  static bool geminiSwitch = false;

  /// The bridge allows live words while speaking (GEMINI_LIVE_ENABLED).
  static bool liveSwitch = false;
  static bool ttsSwitch = false;
  static String ttsVoice = '';
  static int aliasVersion = 0;
  static int examplesSent = 0;
  static int samplesSent = 0;

  /// What VIMO AI has collected in Drive for this ranch (all people).
  static int learnedExamples = 0;
  static int learnedSamples = 0;
  static int examplesSkipped = 0;
  static DateTime? lastSync;
  static String? lastError;

  /// Learned spoken words per registered cow name (from Drive, this
  /// session only).
  static Map<String, List<String>> aliases = const {};

  /// Spoken words used for more than one cow: never resolved silently.
  static Set<String> conflicts = const {};

  static void reset() {
    ttsSwitch = false;
    ttsVoice = '';
    connected = textConsent = voiceConsent = geminiOptIn = geminiVoiceOptIn = geminiSwitch = liveSwitch = false;
    aliasVersion = examplesSent = examplesSkipped = samplesSent = 0;
    learnedExamples = learnedSamples = 0;
    lastSync = null;
    lastError = null;
    aliases = const {};
    conflicts = const {};
  }
}

class _VoiceBridge {
  final Uri url;
  const _VoiceBridge(this.url);

  /// Legacy scope for old local rows (training screen).
  String get scope => _voiceScope();

  /// Gemini may be asked: the bridge's switch is on and this person opted in.
  bool get gemini => VoiceDriveState.geminiSwitch && VoiceDriveState.geminiOptIn;

  static _VoiceBridge? get current {
    if (signedInUid.isEmpty || ranchId().isEmpty) return null;
    final url = _bridgeUrl(
      vimoBridgeUrl.isNotEmpty ? vimoBridgeUrl : settingText(_bridgeUrlSetting, ''),
    );
    return url == null ? null : _VoiceBridge(url);
  }

  Future<Map<String, dynamic>> call(
    String op, [
    Map<String, Object?> fields = const {},
    Duration timeout = const Duration(seconds: 18),
  ]) async {
    final limit = VoiceQuota.of(op);
    if (limit != null && VoiceQuota.blocked(limit)) throw StateError('quota');
    final ranch = ranchId();
    final uid = signedInUid;
    final token = await _firebaseIdToken();
    if (token == null || ranch.isEmpty) throw StateError('session');
    final result = await http
        .post(
          url,
          // Apps Script redirects ContentService responses. A simple request
          // lets the browser follow the redirect without a preflight request.
          headers: {'Content-Type': 'text/plain;charset=UTF-8'},
          body: jsonEncode({
            ...fields,
            'op': op,
            'idToken': token,
            'ranchId': ranch,
          }),
        )
        .timeout(timeout);
    if (result.statusCode != 200) throw StateError('unavailable');
    final payload = asMap(jsonDecode(utf8.decode(result.bodyBytes)));
    // A different person or ranch since the call started: drop the answer.
    if (signedInUid != uid || ranchId() != ranch) throw StateError('session');
    if (limit != null) {
      if (payload['error'] == 'quota') {
        await VoiceQuota.reached(limit);
      } else if (payload['error'] == null) {
        await VoiceQuota.fine(limit);
      }
    }
    if (payload['error'] != null) throw StateError(txt(payload, 'error', 'error'));
    return payload;
  }

  /// Reads consent, the Gemini switch and the active aliases into memory.
  Future<void> refresh() async {
    final status = await call('status');
    final consent = asMap(status['consent']);
    VoiceDriveState.connected = status['drive'] == true;
    VoiceDriveState.textConsent = consent['text'] == true;
    VoiceDriveState.voiceConsent = consent['voice'] == true;
    VoiceDriveState.geminiOptIn = consent['gemini'] == true;
    VoiceDriveState.geminiVoiceOptIn = consent['geminiVoice'] == true;
    VoiceDriveState.geminiSwitch = status['geminiSwitch'] == true;
    VoiceDriveState.ttsSwitch = status['ttsSwitch'] == true;
    VoiceDriveState.ttsVoice = txt(status,'ttsVoice');
    VoiceDriveState.liveSwitch = status['liveSwitch'] == true;
    final learned = asMap(status['learned']);
    VoiceDriveState.learnedExamples = toInt(learned['examples']);
    VoiceDriveState.learnedSamples = toInt(learned['samples']);
    final lessons = await call('lessons');
    final byId = {
      for (final animal in animalsBy('cow'))
        if (txt(animal, 'id').isNotEmpty) txt(animal, 'id'): txt(animal, 'name'),
    };
    final aliases = <String, List<String>>{};
    final rows = lessons['aliases'];
    if (rows is List) {
      for (final raw in rows.take(2000)) {
        final row = asMap(raw);
        final name = byId[txt(row, 'cowId')];
        final spoken = txt(row, 'spoken').trim();
        if (name == null || spoken.isEmpty || spoken.length > 40) continue;
        (aliases[name] ??= []).add(spoken);
      }
    }
    final conflicts = <String>{
      for (final raw in (lessons['conflicts'] is List ? lessons['conflicts'] as List : const []))
        txt(asMap(raw), 'spoken').trim().toLowerCase(),
    };
    VoiceDriveState.aliases = aliases;
    VoiceDriveState.conflicts = conflicts;
    VoiceDriveState.aliasVersion = toInt(lessons['version']);
    VoiceDriveState.lastSync = DateTime.now();
    VoiceDriveState.lastError = null;
    _cloudAliases = null;
  }
}

Future<void>? _driveSync;

/// Loads this person's consent and the ranch's learned aliases from Drive
/// into memory. Failure leaves voice and milk saving working.
Future<void> refreshVoiceLessons() async {
  final bridge = _VoiceBridge.current;
  if (bridge == null) return;
  // A cold start and Voice Milk can race. The second caller must not
  // inspect the AI opt-in flags before the first fetch has finished.
  final pending = _driveSync;
  if (pending != null) {
    try {
      await pending;
    } catch (_) {
      // The original request records the connection error below.
    }
    return;
  }
  final request = bridge.refresh();
  _driveSync = request;
  try {
    await request;
  } catch (error) {
    VoiceDriveState.lastError = '$error'.replaceAll('Bad state: ', '');
    VoiceDiagnostics.log('drive_sync_unavailable', {'error': VoiceDriveState.lastError});
  } finally {
    _driveSync = null;
  }
}

/// Speech-to-text through the owner's bridge and Gemini (Free Tier), for a
/// person who chose "Let Gemini hear my voice". One sentence of 16 kHz WAV
/// goes to the bridge, which checks the free project and the quota, asks
/// Gemini for the words, and returns only text. Nothing is kept anywhere.
class GeminiSpeechToText implements SpeechToTextService {
  GeminiSpeechToText({
    Future<Map<String, dynamic>> Function(String op, Map<String, Object?> fields)? call,
    bool Function()? ready,
  }) : _call = call, // ignore: prefer_initializing_formals
       _ready = ready; // ignore: prefer_initializing_formals

  final Future<Map<String, dynamic>> Function(String op, Map<String, Object?> fields)? _call;
  final bool Function()? _ready;

  @override
  String get name => 'gemini-bridge';

  /// A sentence that takes longer than this is asked again instead of
  /// keeping the owner waiting (a busy Free Tier answers 503 only after
  /// about 20 s).
  static const hearTimeout = Duration(seconds: 14);

  /// The milk reading Gemini gave in the same call, per transcript, so the
  /// dialogue never asks Gemini twice about one sentence. Memory only.
  static final _readings = <String, ({Object? reading, List<String> names})>{};

  /// Takes (and forgets) the reading that came with [transcript].
  static ({Object? reading, List<String> names})? readingFor(String transcript) =>
      _readings.remove(transcript.replaceAll(RegExp(r'\s+'), ' ').trim());

  /// The audio of each recent sentence (memory only), so a sentence the
  /// owner then confirms can become a VIMO AI training sample.
  static final _clips = <String, Uint8List>{};

  /// Takes (and forgets) the audio whose words were [heard], matching the
  /// words as Gemini wrote them or after VIMO's own corrections.
  static Uint8List? clipFor(String heard, String Function(String) rewrite) {
    final want = heard.replaceAll(RegExp(r'\s+'), ' ').trim();
    for (final key in _clips.keys.toList().reversed) {
      if (key == want || rewrite(key).replaceAll(RegExp(r'\s+'), ' ').trim() == want) {
        return _clips.remove(key);
      }
    }
    return null;
  }

  static void forgetReadings() {
    _readings.clear();
    _clips.clear();
  }

  /// Keeps the audio of a sentence heard by live words (memory only, the
  /// same eight-clip limit), for VIMO AI learning after a confirmed save.
  static void rememberClip(String text, Uint8List wav) {
    final clean = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.isEmpty) return;
    if (_clips.length >= 8) _clips.remove(_clips.keys.first);
    _clips[clean] = wav;
  }

  @override
  bool get configured =>
      _ready?.call() ??
      (_VoiceBridge.current != null &&
          VoiceDriveState.geminiSwitch &&
          VoiceDriveState.geminiVoiceOptIn);

  @override
  Future<String?> transcribe(
    Uint8List wav, {
    required String locale,
    List<String> hints = const [],
  }) async {
    if (!configured) {
      throw const SpeechServiceFailure(CaptureError.recognitionUnavailable);
    }
    // At most 15 s of 16 kHz mono 16-bit audio.
    if (wav.length < 44 || wav.length > 44 + 16000 * 2 * 15) return null;
    final bridge = _VoiceBridge.current;
    final call = _call ??
        (bridge == null
            ? null
            : (String op, Map<String, Object?> fields) =>
                bridge.call(op, fields, hearTimeout));
    if (call == null) {
      throw const SpeechServiceFailure(CaptureError.recognitionUnavailable);
    }
    final names = [
      for (final h in hints.take(40))
        if (h.trim().isNotEmpty && h.trim().length <= 40) h.trim(),
    ];
    final Map<String, dynamic> reply;
    try {
      reply = await call('hear', {
        'audio': base64Encode(wav),
        'locale': locale,
        'hints': names,
        'geminiVoiceOptIn': true,
      });
    } on TimeoutException {
      // Slow this once: ask again, keep listening.
      throw const SpeechMissed(CaptureError.offline);
    } catch (error) {
      final code = '$error'.replaceAll('Bad state: ', '');
      if (code == 'quota') {
        throw const SpeechServiceFailure(CaptureError.quota);
      }
      // Gemini or the bridge busy for a moment, or a dropped connection:
      // this sentence is missed, the conversation goes on.
      if (code == 'busy' || code == 'overloaded' || code == 'unavailable') {
        throw const SpeechMissed(CaptureError.recognitionUnavailable);
      }
      if (code.contains('ClientException') ||
          code.contains('SocketException') ||
          code.contains('XMLHttpRequest')) {
        throw const SpeechMissed(CaptureError.offline);
      }
      // Not set up, not allowed or not free: say so and stop.
      throw const SpeechServiceFailure(CaptureError.recognitionUnavailable);
    }
    final text = reply['text'];
    if (reply['schema'] != 'vimo.hear.v1' || text is! String || text.length > 400) {
      return null;
    }
    final clean = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.isEmpty) return null;
    if (_readings.length >= 8) _readings.remove(_readings.keys.first);
    _readings[clean] = (reading: reply['reading'], names: names);
    if (_clips.length >= 8) _clips.remove(_clips.keys.first);
    _clips[clean] = wav;
    return clean;
  }
}

/// This phone's choice: show live words while speaking (VIMO Voice 2.0).
/// Explicit device choices win over the consent-dependent default.
const voiceLiveWordsSetting = 'voiceLiveWords';

bool voiceLiveWordsChosen() => settingValue(voiceLiveWordsSetting,
    companionFlag('liveDefaultOn',true) && VoiceDriveState.liveSwitch &&
    VoiceDriveState.geminiVoiceOptIn && VoiceDriveState.geminiSwitch) == true;

/// Live words through the owner's bridge: a one-use, short-lived token for
/// Google's streaming speech-to-text (Free Tier). Used only when this phone
/// chose it, the bridge allows it, and this person lets Gemini hear their
/// voice (the same choice as sentence-by-sentence hearing).
class BridgeLiveWords implements LiveWords {
  BridgeLiveWords({
    Future<Map<String, dynamic>> Function(String op, Map<String, Object?> fields)? call,
    bool Function()? ready,
  }) : _call = call, // ignore: prefer_initializing_formals
       _ready = ready; // ignore: prefer_initializing_formals

  final Future<Map<String, dynamic>> Function(String op, Map<String, Object?> fields)? _call;
  final bool Function()? _ready;

  static final _url = RegExp(
    r'^wss://generativelanguage\.googleapis\.com/ws/[A-Za-z0-9._]+$',
  );

  @override
  bool get enabled =>
      _ready?.call() ??
      (voiceLiveWordsChosen() &&
          VoiceDriveState.liveSwitch &&
          !VoiceQuota.blocked(AiLimit.live) &&
          GeminiSpeechToText().configured);

  @override
  Future<LiveTicket> ticket({List<String> hints = const []}) async {
    final bridge = _VoiceBridge.current;
    final call = _call ??
        (bridge == null
            ? null
            : (String op, Map<String, Object?> fields) =>
                bridge.call(op, fields, const Duration(seconds: 10)));
    if (call == null) throw const LiveUnavailable('setup');
    if (_call==null && Hive.isBoxOpen('settings')) {
      final box=Hive.box('settings');
      const key='vimoLiveTicketBudget';
      final row=box.get(key);
      final used=row is Map && row['day']==_voiceDay ? toInt(row['used']) : 0;
      // This phone's own daily share: later sentences are written down whole.
      if (used >= 80) throw const LiveUnavailable('quota');
      await box.put(key,{'day':_voiceDay,'used':used+1});
    }
    final names = [
      for (final h in hints.take(40))
        if (h.trim().isNotEmpty && h.trim().length <= 40) h.trim(),
    ];
    final Map<String, dynamic> reply;
    try {
      reply = await call('live', {'geminiVoiceOptIn': true, 'hints': names});
    } on TimeoutException {
      throw const LiveUnavailable('timeout');
    } catch (error) {
      final code = '$error'.replaceAll('Bad state: ', '');
      throw LiveUnavailable(
        const {'off', 'quota', 'billing', 'consent', 'access', 'overloaded'}.contains(code)
            ? code
            : 'unavailable',
      );
    }
    final url = reply['url'];
    final token = reply['token'];
    final setup = reply['setup'];
    if (reply['schema'] != 'vimo.live.v1' ||
        url is! String ||
        !_url.hasMatch(url) ||
        token is! String ||
        token.isEmpty ||
        token.length > 4096 ||
        token.contains(RegExp(r'\s')) ||
        setup is! Map ||
        setup['model'] is! String) {
      throw const LiveUnavailable('reply');
    }
    return LiveTicket(url, token, jsonEncode(setup));
  }
}

/// Kept for callers of the old local-sync path: now reloads from Drive.
void _queueDriveSync() {}

/// Language tag of a sentence for the learning record.
String _exampleLanguage(String text) {
  final tamil = RegExp(r'[஀-௿]').hasMatch(text);
  final latin = RegExp(r'[A-Za-z]').hasMatch(text);
  return tamil && latin ? 'mixed' : (tamil ? 'ta' : 'en');
}

String _randomEventId() {
  final r = math.Random.secure();
  return [for (var i = 0; i < 16; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
}

/// After the existing milk write succeeded: one minimal, verified example
/// to Drive, sent from memory while this session is still current. On
/// failure it retries briefly, then is dropped (no device queue).
Future<bool> sendVerifiedMilkExample({
  required String heard,
  required String cowName,
  required String cowSpoken,
  required double litres,
  required String session,
  required bool corrected,
  required String provenance,
  bool Function()? stillCurrent,
}) async {
  final bridge = _VoiceBridge.current;
  if (bridge == null || !VoiceDriveState.textConsent) return false;
  final cow = milkCowByName(cowName);
  final cowId = cow == null ? '' : txt(cow, 'id');
  final text = heard.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (cowId.isEmpty || text.isEmpty || text.length > 160 ||
      !RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(cowId)) {
    return false;
  }
  // Only plain milk sentences: no contact details, money or long numbers.
  final (request, skip) = buildMilkGeminiRequest(text, const {});
  if (request == null && skip != MilkGeminiSkip.noMilkWords) return false;
  final example = {
    'schema': 'vimo.example.v1',
    'eventId': _randomEventId(),
    'lang': _exampleLanguage(text),
    'text': text,
    'cowId': cowId,
    'cowSpoken': cowSpoken.trim().length > 40 ? cowSpoken.trim().substring(0, 40) : cowSpoken.trim(),
    'litres': litres,
    'session': session,
    'intent': 'milk_record',
    'label': corrected ? 'corrected' : 'confirmed',
    'provenance': provenance,
    'datasetVersion': 1,
  };
  for (var attempt = 0; attempt < 3; attempt++) {
    if (stillCurrent != null && !stillCurrent()) break;
    if (!VoiceDriveState.textConsent) break;
    try {
      await bridge.call('example', {'example': example});
      VoiceDriveState.examplesSent++;
      return true;
    } catch (error) {
      if ('$error'.contains('consent') || '$error'.contains('access')) break;
      await Future<void>.delayed(Duration(seconds: 1 + attempt * 2));
    }
  }
  VoiceDriveState.examplesSkipped++;
  return false;
}

/// Confirmed voice clips after which VIMO's own speech model is worth
/// training and testing against Gemini (about 1.5–2 hours of speech).
const vimoAiSampleGoal = 2000;

/// After a confirmed save: the sentence's audio with Gemini's words and
/// what the owner confirmed goes to the private Drive, as training data for
/// VIMO's own speech model. Only for a person who turned VIMO AI on, only
/// when the words matched what was confirmed. Retries briefly, then drops.
Future<bool> sendVerifiedVoiceSample({
  required Uint8List wav,
  required String transcript,
  required String cowName,
  required double litres,
  required String session,
  bool Function()? stillCurrent,
}) async {
  final bridge = _VoiceBridge.current;
  if (bridge == null || !VoiceDriveState.textConsent || !VoiceDriveState.voiceConsent) {
    return false;
  }
  final cow = milkCowByName(cowName);
  final cowId = cow == null ? '' : txt(cow, 'id');
  final text = transcript.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (!RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(cowId) ||
      text.isEmpty ||
      text.length > 160 ||
      wav.length < 44 ||
      wav.length > 44 + 16000 * 2 * 15) {
    return false;
  }
  final body = {
    'eventId': _randomEventId(),
    'wav': base64Encode(wav),
    'transcript': text,
    'label': {'cowId': cowId, 'litres': litres, 'session': session, 'heardBy': 'gemini'},
  };
  for (var attempt = 0; attempt < 3; attempt++) {
    if (stillCurrent != null && !stillCurrent()) break;
    if (!VoiceDriveState.voiceConsent) break;
    try {
      await bridge.call('sample', body);
      VoiceDriveState.samplesSent++;
      return true;
    } catch (error) {
      if ('$error'.contains('consent') || '$error'.contains('access')) break;
      await Future<void>.delayed(Duration(seconds: 1 + attempt * 2));
    }
  }
  return false;
}

// --- screen ----------------------------------------------------------------------

/// "VIMO Voice": read-only learning status, consents, provider state and
/// the deliberate data actions. No Train button, no uploads to do.
class VoiceBridgeScreen extends StatefulWidget {
  const VoiceBridgeScreen({super.key});

  @override
  State<VoiceBridgeScreen> createState() => _VoiceBridgeScreenState();
}

class _VoiceBridgeScreenState extends State<VoiceBridgeScreen> {
  late final _url = TextEditingController(text: _VoiceBridge.current?.url.toString());
  bool _busy = false;
  List<String> _legacyCaches = const [];
  int _legacyRecordings = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    await refreshVoiceLessons();
    final caches = await legacyEarCaches();
    var recordings = 0;
    try {
      await _openTrainingBoxes();
      recordings = Hive.box(_trainingBox).length;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _legacyCaches = caches;
      _legacyRecordings = recordings;
      _busy = false;
    });
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final url = _bridgeUrl(_url.text);
    if (url == null) {
      snack(context, bi('Enter the VIMO bridge web app URL (ends with /exec)', 'VIMO bridge web app முகவரியை உள்ளிடுங்கள் (/exec என முடியும்)'), tone: SnackTone.error);
      return;
    }
    setState(() => _busy = true);
    try {
      await _VoiceBridge(url).refresh();
      await setSetting(_bridgeUrlSetting, url.toString());
      // The old access code is no longer used: remove it from this phone.
      if (Hive.isBoxOpen(voiceLearningBox)) {
        await Hive.box(voiceLearningBox).delete(_bridgeKey(_voiceScope()));
      }
      if (!mounted) return;
      snack(context, bi('Google Drive connected', 'Google Drive இணைந்தது'), tone: SnackTone.success);
    } catch (error) {
      if (mounted) {
        snack(context, bi(
          'Could not connect. Check the bridge deployment (version 2).',
          'இணைக்க முடியவில்லை. Bridge வெளியீட்டைச் (பதிப்பு 2) சரிபாருங்கள்.',
        ), tone: SnackTone.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setConsent({bool? text, bool? voice, bool? gemini, bool? geminiVoice}) async {
    final bridge = _VoiceBridge.current;
    if (bridge == null) return;
    final nextText = text ?? VoiceDriveState.textConsent;
    setState(() => _busy = true);
    try {
      await bridge.call('consent', {
        'text': nextText,
        'voice': nextText && (voice ?? VoiceDriveState.voiceConsent),
        'gemini': gemini ?? VoiceDriveState.geminiOptIn,
        'geminiVoice': geminiVoice ?? VoiceDriveState.geminiVoiceOptIn,
      });
      await bridge.refresh();
    } catch (_) {
      if (mounted) {
        snack(context, bi('Could not save the choice. Try again.', 'தேர்வைச் சேமிக்க முடியவில்லை. மீண்டும் முயலுங்கள்.'), tone: SnackTone.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteMine() async {
    final bridge = _VoiceBridge.current;
    if (bridge == null) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(bi('Delete my VIMO learning data?', 'என் VIMO கற்றல் தரவை நீக்கவா?')),
        content: Text(bi(
          'Deletes the examples and voice samples you contributed from Drive and your kept talks with VIMO, and turns learning off for you. Milk records are not touched.',
          'நீங்கள் கொடுத்த உதாரணங்களும் குரல் மாதிரிகளும் Drive-இலிருந்தும், சேமித்த VIMO உரையாடல்களும் நீக்கப்படும்; உங்களுக்குக் கற்றல் நிறுத்தப்படும். பால் பதிவுகள் மாறாது.',
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(bi('Cancel', 'ரத்து'))),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(bi('Delete', 'நீக்கு'))),
        ],
      ),
    );
    if (sure != true) return;
    setState(() => _busy = true);
    try {
      await deleteMyTalks();
      await bridge.call('deleteMine');
      await bridge.refresh();
      if (mounted) snack(context, bi('Deleted', 'நீக்கப்பட்டது'), tone: SnackTone.success);
    } catch (_) {
      if (mounted) snack(context, bi('Could not delete. Try again.', 'நீக்க முடியவில்லை. மீண்டும் முயலுங்கள்.'), tone: SnackTone.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeLegacyModels() async {
    final removed = await removeLegacyEarCaches();
    if (!mounted) return;
    setState(() => _legacyCaches = const []);
    snack(context, bi('Removed $removed old voice model downloads from this phone', 'இந்த போனிலிருந்து பழைய $removed குரல் மாடல் பதிவிறக்கங்கள் நீக்கப்பட்டன'), tone: SnackTone.success);
  }

  Widget _fact(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(label)),
        const SizedBox(width: 12),
        Flexible(child: Text(value, textAlign: TextAlign.end, style: const TextStyle(fontWeight: FontWeight.w600))),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final bridge = _VoiceBridge.current;
    final s = VoiceDriveState.lastSync;
    final geminiHears = GeminiSpeechToText().configured;
    final vimoAiOn = VoiceDriveState.textConsent &&
        VoiceDriveState.voiceConsent &&
        VoiceDriveState.geminiOptIn &&
        VoiceDriveState.geminiVoiceOptIn;
    return Scaffold(
      appBar: AppBar(
        leading: const _BackButton(),
        title: Text(bi('VIMO Voice', 'VIMO குரல்')),
      ),
      body: Shell(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(bi('Status', 'நிலை'), style: Theme.of(context).textTheme.titleMedium),
            _fact(bi('Speech recognition (iPhone)', 'குரல் அறிதல் (iPhone)'), geminiHears
                ? (BridgeLiveWords().enabled
                    ? bi('Gemini live words (Free Tier)', 'Gemini live எழுத்து (இலவசம்)')
                    : bi('Gemini (Free Tier)', 'Gemini (இலவசம்)'))
                : bi('Not set up — use Manual Entry', 'அமைக்கப்படவில்லை — கையால் பதிவு செய்யுங்கள்')),
            _fact('Google Drive', bridge == null
                ? bi('Not connected', 'இணைக்கப்படவில்லை')
                : VoiceDriveState.connected
                    ? bi('Connected', 'இணைந்துள்ளது')
                    : (VoiceDriveState.lastError == null ? '…' : bi('Unavailable', 'கிடைக்கவில்லை'))),
            _fact('Gemini', !VoiceDriveState.geminiSwitch
                ? bi('Off', 'அணைக்கப்பட்டுள்ளது')
                : VoiceDriveState.geminiOptIn
                    ? bi('On for unclear milk sentences', 'தெளிவில்லாத பால் வாக்கியங்களுக்கு இயங்கும்')
                    : bi('Available, not chosen', 'கிடைக்கும், தேர்வு செய்யவில்லை')),
            _fact(bi('VIMO AI has learned from', 'VIMO AI கற்றது'),
                bi('${VoiceDriveState.learnedExamples} confirmed sentences · ${VoiceDriveState.learnedSamples} voice clips',
                    '${VoiceDriveState.learnedExamples} உறுதிசெய்த வாக்கியங்கள் · ${VoiceDriveState.learnedSamples} குரல் மாதிரிகள்')),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      minHeight: 6,
                      value: (VoiceDriveState.learnedSamples / vimoAiSampleGoal).clamp(0, 1).toDouble(),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    bi('Own voice model: about $vimoAiSampleGoal confirmed voice clips are needed before VIMO can be tested without Gemini.',
                        'சொந்தக் குரல் மாடல்: Gemini இல்லாமல் VIMO-வைச் சோதிக்க சுமார் $vimoAiSampleGoal உறுதிசெய்த குரல் மாதிரிகள் தேவை.'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
            _fact(bi('Learned cow words', 'கற்ற மாட்டுச் சொற்கள்'),
                '${VoiceDriveState.aliases.values.fold<int>(0, (n, l) => n + l.length)} · v${VoiceDriveState.aliasVersion}'),
            _fact(bi('Examples sent this session', 'இந்த அமர்வில் அனுப்பிய உதாரணங்கள்'),
                '${VoiceDriveState.examplesSent}${VoiceDriveState.examplesSkipped > 0 ? ' (${VoiceDriveState.examplesSkipped} ${bi('skipped', 'தவிர்க்கப்பட்டது')})' : ''}'),
            _fact(bi('Last update', 'கடைசிப் புதுப்பிப்பு'), s == null ? '—' : '${s.hour.toString().padLeft(2, '0')}:${s.minute.toString().padLeft(2, '0')}'),
            _fact(bi('What learning updates', 'கற்றல் எதை மாற்றுகிறது'),
                bi('Daily: cow-name words, automatically. The voice clips are kept for training VIMO\'s own speech model.',
                    'தினமும் தானாக: மாட்டுப் பெயர்ச் சொற்கள். குரல் மாதிரிகள் VIMO-வின் சொந்தக் குரல் மாடலைப் பயிற்றுவிக்கச் சேமிக்கப்படுகின்றன.')),
            const SizedBox(height: 16),
            if (bridge == null || vimoBridgeUrl.isEmpty) ...[
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                decoration: fieldStyle(bi('VIMO bridge web app URL', 'VIMO bridge web app முகவரி')),
                enabled: !_busy,
              ),
              const SizedBox(height: 8),
              LiquidButton(label: bi('Connect Google Drive', 'Google Drive இணை'), busy: _busy, onPressed: _connect),
              const SizedBox(height: 16),
            ],
            if (bridge != null) ...[
              SwitchListTile.adaptive(
                key: const ValueKey('vimo-ai-switch'),
                title: Text(
                  bi('VIMO AI for my voice', 'என் குரலுக்கு VIMO AI'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(bi(
                  'Say the cow and litres on iPhone; Gemini (Free Tier) writes each milk sentence down and VIMO asks you to confirm. Every confirmed entry — the short sentence and its voice clip — is saved to your private Google Drive, so VIMO learns your words and can later replace Gemini. Google may use Free Tier content, including the audio, to improve its products, and people at Google may listen to it. Only milk entries; nothing else is recorded. Each family member decides for their own voice; turn off any time.',
                  'iPhone-இல் மாடும் லிட்டரும் சொல்லுங்கள்; ஒவ்வொரு பால் வாக்கியத்தையும் Gemini (இலவசம்) எழுத்தாக்கும், VIMO உங்களிடம் உறுதி கேட்கும். உறுதிசெய்த ஒவ்வொரு பதிவும் — சிறிய வாக்கியமும் அதன் குரலும் — உங்கள் தனிப்பட்ட Google Drive-இல் சேமிக்கப்படும்; அதனால் VIMO உங்கள் சொற்களைக் கற்று, பின்னர் Gemini இல்லாமலே வேலை செய்யும். இலவச நிலையில் இந்தக் குரல் உட்பட உள்ளடக்கத்தை Google தன் சேவைகளை மேம்படுத்தப் பயன்படுத்தலாம்; Google ஊழியர்கள் கேட்கவும் கூடும். பால் பதிவு மட்டும்; வேறு எதுவும் பதிவாகாது. குடும்பத்தில் ஒவ்வொருவரும் தங்கள் குரலுக்குத் தாமே முடிவு செய்வார்கள்; எப்போது வேண்டுமானாலும் அணைக்கலாம்.',
                )),
                value: vimoAiOn,
                onChanged: _busy || !VoiceDriveState.connected || !VoiceDriveState.geminiSwitch
                    ? null
                    : (v) => _setConsent(text: v, voice: v, gemini: v, geminiVoice: v),
              ),
              if (!VoiceDriveState.geminiSwitch && VoiceDriveState.connected)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    bi('Gemini is not switched on in the bridge yet (GEMINI_ENABLED).', 'Bridge-இல் Gemini இன்னும் இயக்கப்படவில்லை (GEMINI_ENABLED).'),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              SwitchListTile.adaptive(
                key: const ValueKey('vimo-live-words-switch'),
                title: Text(
                  bi('Live words while I speak (test)', 'பேசும்போதே எழுத்து (சோதனை)'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(bi(
                  'Words appear as you speak, and a full entry is understood sooner. Your speech goes straight from this phone to Google\'s free live speech service (the same Free Tier terms as above) with a short-lived pass from your bridge; the Gemini key never reaches the phone. VIMO still asks you to confirm every entry. Turn off any time to go back to sentence-by-sentence.',
                  'நீங்கள் பேசும்போதே சொற்கள் தெரியும்; முழுப் பதிவு சீக்கிரம் புரியும். உங்கள் குரல் இந்த phone-இலிருந்து நேரடியாக Google-இன் இலவச live குரல் சேவைக்குச் செல்லும் (மேலே உள்ள அதே இலவச நிபந்தனைகள்); உங்கள் bridge தரும் குறுகிய நேர அனுமதியுடன் மட்டும் — Gemini key phone-க்கு வராது. ஒவ்வொரு பதிவையும் VIMO இப்போதும் உறுதி கேட்கும். எப்போது வேண்டுமானாலும் அணைத்தால், பழையபடி வாக்கியம் வாக்கியமாக வேலை செய்யும்.',
                )),
                value: voiceLiveWordsChosen() && VoiceDriveState.liveSwitch,
                onChanged: _busy || !VoiceDriveState.liveSwitch || !vimoAiOn
                    ? null
                    : (v) async {
                        await setSetting(voiceLiveWordsSetting, v);
                        VoiceDiagnostics.log('live_words_choice', {'on': v});
                        if (mounted) setState(() {});
                      },
              ),
              if (!VoiceDriveState.liveSwitch && VoiceDriveState.connected && VoiceDriveState.geminiSwitch)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    bi('Live words are not switched on in the bridge yet (GEMINI_LIVE_ENABLED).', 'Bridge-இல் live எழுத்து இன்னும் இயக்கப்படவில்லை (GEMINI_LIVE_ENABLED).'),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              SwitchListTile.adaptive(
                key: const ValueKey('vimo-talks-switch'),
                title: Text(
                  bi('Keep my talks with VIMO', 'என் VIMO உரையாடல்களைச் சேமி'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(_talksExplained()),
                value: _talksChoice() == true,
                onChanged: (v) async {
                  await setSetting(accountSetting(_keepTalks), v);
                  if (mounted) setState(() {});
                },
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy ? null : _deleteMine,
                child: Text(bi('Delete my learning data', 'என் கற்றல் தரவை நீக்கு')),
              ),
            ],
            if (_legacyRecordings > 0)
              TextButton(
                onPressed: () => push(context, const TrainVimoScreen()),
                child: Text(bi(
                  'Review $_legacyRecordings old recordings on this phone (move to Drive or delete)',
                  'இந்த போனில் உள்ள பழைய $_legacyRecordings பதிவுகளைப் பாருங்கள் (Drive-க்கு நகர்த்து அல்லது நீக்கு)',
                )),
              ),
            if (_legacyCaches.isNotEmpty)
              TextButton(
                onPressed: _removeLegacyModels,
                child: Text(bi('Remove old voice model downloads from this phone', 'இந்த போனில் உள்ள பழைய குரல் மாடல் பதிவிறக்கங்களை நீக்கு')),
              ),
          ],
        ),
      ),
    );
  }
}
