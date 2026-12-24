part of 'main.dart';

bool companionFlag(String name, [bool fallback = false]) =>
    settingValue(accountSetting(name), fallback) == true;

String get _voiceDay => DateTime.now().toUtc()
    .add(const Duration(hours: 5, minutes: 30)).toIso8601String().split('T').first;

/// The free limits, kept apart: a limit on recorded replies or on live words
/// must never stop VIMO from hearing.
enum AiLimit { hear, read, live, clips }

/// After "quota" the same service is left alone for a while: a minute first
/// (Google also limits calls per minute), then longer each time in a row.
/// Nothing ever moves to a paid service.
class VoiceQuota {
  VoiceQuota._();
  static const _rest = [Duration(minutes: 1), Duration(minutes: 10), Duration(hours: 1)];

  static AiLimit? of(String op) => switch (op) {
    'hear' => AiLimit.hear,
    'milk' => AiLimit.read,
    'live' => AiLimit.live,
    'voiceLine' || 'voiceLines' => AiLimit.clips,
    _ => null,
  };

  static String _key(AiLimit limit) => accountSetting('voiceLimit_${limit.name}');
  static Map<String, dynamic> _row(AiLimit limit) => asMap(settingValue(_key(limit), null));

  static bool blocked(AiLimit limit) =>
      toInt(_row(limit)['until']) > DateTime.now().millisecondsSinceEpoch;

  static Future<void> reached(AiLimit limit) async {
    final strikes = toInt(_row(limit)['strikes']);
    final rest = _rest[strikes.clamp(0, _rest.length - 1)];
    await setSetting(_key(limit), {
      'until': DateTime.now().add(rest).millisecondsSinceEpoch,
      'strikes': strikes + 1,
    });
    VoiceDiagnostics.log('quota', {'service': limit.name, 'restMinutes': rest.inMinutes});
  }

  static Future<void> fine(AiLimit limit) async {
    if (_row(limit).isNotEmpty) await setSetting(_key(limit), null);
  }
}

bool get _quotaBlocked => VoiceQuota.blocked(AiLimit.hear);

class VoiceBank {
  static Future<List<dynamic>>? _catalogue;
  static Future<List<dynamic>> lines() => _catalogue ??= rootBundle
      .loadString('assets/voice/catalogue.json').then((s) => jsonDecode(s) as List);
  static final _pending = <String>{};
  static Future<Box<dynamic>>? _cache;
  static bool get allowed => VoiceDriveState.ttsSwitch &&
      VoiceDriveState.geminiVoiceOptIn && VoiceDriveState.geminiSwitch &&
      _voiceScope().isNotEmpty && canRecordEntries;

  static Map<String,Object?>? slot(String text) {
    if (!Hive.isBoxOpen('animals')) return null;
    for(final cow in animalsBy('cow')){
      final name=txt(cow,'nameTamil').trim().isNotEmpty?txt(cow,'nameTamil').trim():txt(cow,'name').trim();
      if(!RegExp(r'^[஀-௿]{1,32}( [஀-௿]{1,12})?$').hasMatch(name))continue;
      final prefix='${tamilDative(name)} ';
      if(!text.startsWith(prefix))continue;
      final rest=text.substring(prefix.length);
      final id=txt(cow,'id');
      if(rest=='எத்தனை லிட்டர்?')return {'id':'litresFor','cowId':id};
      final match=RegExp(r'^(\d+(?:\.\d{1,2})?) லிட்டர்( சேர்த்தேன்\.|\. சேர்க்கவா\?)$').firstMatch(rest);
      if(match==null)continue;
      final q=double.parse(match[1]!)*4;
      if(q!=q.roundToDouble()||q<1||q>160)continue;
      return {'id':rest.endsWith('?')?'askAdd':'drafted','cowId':id,'quarters':q.toInt()};
    }
    return null;
  }

  static Future<void> fill(String text) async {
    try {
      if (allowed && !VoiceQuota.blocked(AiLimit.clips)) await read(text,generate:true);
    } catch (_) { /* A miss never blocks the next command. */ }
  }

  static Future<Uint8List?> read(String text, {String? audition, bool generate = false}) async {
    if (!allowed) return null;
    final scope = _voiceScope();
    final voice = audition ?? VoiceDriveState.ttsVoice;
    if (voice.isEmpty) return null;
    final catalogue = await lines();
    final fixed = catalogue.where((v) => v['ta'] == text).firstOrNull;
    final line=fixed==null?slot(text):<String,Object?>{'id':fixed['id']};
    if (line == null) return null; // No free-text synthesis.
    final hash = sha256.convert(utf8.encode(text)).toString();
    final key = '$scope/$voice/$hash';
    final box = await (_cache ??= Hive.openBox('vimo_reply_audio'));
    if (scope != _voiceScope() || !allowed) return null;
    final hit = box.get(key);
    if (hit is Uint8List) return hit;
    if (!generate || VoiceQuota.blocked(AiLimit.clips) || !_pending.add(key)) return null;
    try {
      if (line.containsKey('cowId')) {
        final budget='requests/$scope';
        final stats=box.get(budget);
        final used=stats is Map && stats['day']==_voiceDay?List<String>.from(stats['items']):<String>[];
        if(used.length>=30 || used.contains(hash))return null;
        await box.put(budget,{'day':_voiceDay,'items':[...used,hash]});
        if(scope!=_voiceScope()||!allowed)return null;
      }
      final data = await _VoiceBridge.current!.call('voiceLine', {
        ...line, 'geminiVoiceOptIn': true,
        'audition': ?audition,
      });
      if (data['hash'] != hash || data['voice'] != voice || data['id'] != line['id'] ||
          !allowed || scope != _voiceScope()) { return null; }
      final bytes = base64Decode(data['wav'] as String);
      if (bytes.length < 44 || bytes.length > 680000) return null;
      await box.put(key, bytes);
      return bytes;
    } finally {
      _pending.remove(key);
    }
  }

  static Future<void> warm(bool Function() active) async {
    if (!allowed || !active() || VoiceQuota.blocked(AiLimit.clips)) return;
    final scope = _voiceScope();
    try {
      final result = await _VoiceBridge.current!.call('voiceLines', {'geminiVoiceOptIn':true});
      final ids = result['ids'] as List;
      for (final line in await lines()) {
        if (!active() || !allowed || scope != _voiceScope() || VoiceQuota.blocked(AiLimit.clips)) break;
        if (ids.contains(line['id'])) await read(line['ta'], generate:true);
      }
    } catch (_) { /* Unavailable or pre-upgrade bridge. */ }
  }
}

enum SpeechStatus { idle, preparing, playing, failed }

/// One reply at a time: when it is really heard (never guessed), how long it
/// has been playing, and the mouth shapes that belong to its sounds.
class VoiceOut {
  final status = ValueNotifier(SpeechStatus.idle);
  final clock = Stopwatch();
  final lips = LipSync();
  int _epoch = 0;
  VoidCallback? _halt;

  /// Ends the reply now, and the mouth with it.
  void cancel() {
    _epoch++;
    clock.stop();
    lips.stop();
    status.value = SpeechStatus.idle;
    final halt = _halt;
    _halt = null;
    halt?.call();
  }

  /// Plays [text] with [play], which reports the real start (and the length
  /// in ms when it is known) and completes with how it ended. [audio] is the
  /// recording, if it is one: the mouth then follows its sound.
  Future<SpeakOutcome> say(
    String text,
    Future<SpeakOutcome> Function(void Function(int ms) started) play, {
    required VoidCallback stop,
    Uint8List? audio,
    VoidCallback? onStart,
  }) async {
    final epoch = ++_epoch;
    lips.prepare(text, audio);
    status.value = SpeechStatus.preparing;
    _halt = stop;
    var started = false;
    var outcome = SpeakOutcome.failed;
    try {
      outcome = await play((ms) {
        if (epoch != _epoch || started || status.value != SpeechStatus.preparing) return;
        started = true;
        clock..reset()..start();
        lips.start();
        status.value = SpeechStatus.playing;
        VoiceDiagnostics.log('tts_started', {'tier': ms > 0 ? 'clip' : 'approximate'});
        onStart?.call();
      }).timeout(speakingLimit(text) + const Duration(seconds: 12));
    } catch (_) {
      if (epoch == _epoch) stop();
    }
    if (epoch != _epoch) return SpeakOutcome.stopped;
    // "Done" without a start was never heard.
    if (outcome == SpeakOutcome.done && !started) outcome = SpeakOutcome.failed;
    clock.stop();
    lips.stop();
    _halt = null;
    final silent = outcome == SpeakOutcome.failed || outcome == SpeakOutcome.blocked;
    status.value = silent ? SpeechStatus.failed : SpeechStatus.idle;
    VoiceDiagnostics.log(silent ? 'tts_failed' : 'tts_ended', {'outcome': outcome.name});
    return outcome;
  }
}

/// A recorded reply through the capture's own audio, so the microphone is
/// left alone.
Future<SpeakOutcome> playReply(Uint8List wav, void Function(int ms) started) async =>
    switch (await playReplyClip(wav, started)) {
      'ended' => SpeakOutcome.done,
      'cancelled' => SpeakOutcome.stopped,
      _ => SpeakOutcome.failed,
    };

// Export timing and result codes only. Never forward the full diagnostics store.
String companionMetrics(Iterable<VoiceEvent> events) {
  const kinds = {'tts_started','tts_ended','tts_failed','capture_diag','asr_done',
    'capture_error','live_state','first_words','feedback_unavailable'};
  const numbers = {'firstPartialMs','finalAfterEndMs','ms','sent','chunks','interimGrowth','interimReplace'};
  return jsonEncode([for (final e in events.where((e)=>kinds.contains(e.type)).toList().reversed.take(200))
    {'t':e.time.toUtc().toIso8601String(),'event':e.type,
      if (const {'clip','approximate'}.contains(e.details['tier'])) 'tier':e.details['tier'],
      for(final k in numbers) if(e.details[k] is int) k:e.details[k]}]);
}

class CompanionSettings extends StatefulWidget {
  const CompanionSettings({super.key});
  @override
  State<CompanionSettings> createState() => _CompanionSettingsState();
}
class _CompanionSettingsState extends State<CompanionSettings> {
  String voice = 'Sulafat', result = '';
  bool busy = false;
  @override
  void dispose() {
    if (kIsWeb) closePreview();
    super.dispose();
  }
  Future<void> _sample(int i) async {
    if (busy) return;
    setState(() => busy=true);
    try {
      openPreview();
      final line = (await VoiceBank.lines())[i]['ta'] as String;
      final bytes = await VoiceBank.read(line,audition:voice,generate:true);
      if (!mounted || bytes == null) throw StateError('setup');
      final status = await playReplyClip(bytes,(_){},preview:true);
      result = status=='ended' ? line : 'குரல் கிடைக்கவில்லை';
    } catch (_) {
      result = VoiceQuota.blocked(AiLimit.clips) ? 'இலவச AI அளவு இப்போதைக்கு முடிந்தது. சிறிது நேரம் கழித்து முயலுங்க.' : 'Bridge அனுமதி, குரல் அமைப்பு மற்றும் இணையத்தைச் சரிபாருங்க.';
    } finally {
      if (mounted) setState(()=>busy=false);
    }
  }
  @override
  Widget build(BuildContext context) {
    const flags = {
      'liveDefaultOn':'நேரலை எழுத்து முன்னுரிமை',
      'softIdle':'இடைவேளையில் மைக்கைத் தயாராக வைக்கவும்',
      'captureEverywhere':'Android Chrome மைக் சோதனை',
      'englishTanglish':'தமிழ்க் குரல் இல்லையெனில் ஆங்கிலக் குரல்',
      'mascotLab':'மஸ்காட் சோதனை', 'vimoLivingMascot':'VIMO • சோதனை ஓவியம்',
    };
    return Scaffold(appBar: AppBar(title: const Text('VIMO • சோதனை')),body:ListView(
      padding:const EdgeInsets.all(16),children:[
        for (final item in flags.entries)
          SwitchListTile(title:Text(item.value),
            value:companionFlag(item.key, const {'englishTanglish','liveDefaultOn'}.contains(item.key)),
            onChanged:(v) async {
              await setSetting(accountSetting(item.key),v);
              if (mounted) setState((){});
            }),
        if (kDebugMode || (canManageRanch && companionFlag("mascotLab")))
          ListTile(title:const Text("மஸ்காட் சோதனை திறக்கவும்"),onTap:()=>push(context,const MascotLabScreen())),
        ListTile(title:const Text('குரல் சோதனை நேரங்களை நகலெடு'),
          subtitle:const Text('குரல் பதிவும் பேசிய வார்த்தைகளும் இதில் சேராது.'),
          onTap:() async {
            await Clipboard.setData(ClipboardData(text:companionMetrics(VoiceDiagnostics.events())));
            if(context.mounted) { ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content:Text('நகலெடுத்தாச்சு'))); }
          }),
        if (companionFlag("softIdle"))
          DropdownButton<int>(value:toInt(settingValue(accountSetting("softIdleMinutes"),5)).clamp(1,15),
            items:[for(int i=1;i<=15;i++)DropdownMenuItem(value:i,child:Text("$i நிமிடங்கள்"))],
            onChanged:(i) async {await setSetting(accountSetting("softIdleMinutes"),i);if(mounted)setState((){});}), 
        if (kIsWeb) ...[
          const Divider(),
          const Text('குரல் மாதிரி • ஒவ்வொரு புதிய மாதிரியும் இலவச அளவில் ஒரு அழைப்பைப் பயன்படுத்தும்.'),
          DropdownButton<String>(value:voice,items:[
            for (final v in const ['Sulafat','Achird','Vindemiatrix','Leda','Aoede','Despina'])
              DropdownMenuItem(value:v,child:Text(v))
          ],onChanged:busy?null:(v)=>setState(()=>voice=v!)),
          Wrap(children:[for(int i=14;i<=18;i++) IconButton(
            tooltip:'மாதிரி ${i-13}',onPressed:busy?null:()=>_sample(i),
            icon:Text('▶ ${i-13}'))]),
          Text(busy?'காத்திருங்க…':result),
          Text('தேர்வு செய்ததும் Script Properties-ல் GEMINI_TTS_VOICE = $voice என அமைக்கவும்.'),
        ]
      ]));
  }
}
