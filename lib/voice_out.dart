part of 'main.dart';

bool companionFlag(String name, [bool fallback = false]) =>
    settingValue(accountSetting(name), fallback) == true;

String get _voiceDay => DateTime.now().toUtc()
    .add(const Duration(hours: 5, minutes: 30)).toIso8601String().split('T').first;
bool get _quotaBlocked => settingText(accountSetting('voiceQuotaDay'), '') == _voiceDay;
const _quotaText = 'இன்றைய இலவச AI அளவு முடிந்தது. கையால பதிவு பண்ணலாம்.';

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
      if (allowed && !_quotaBlocked) await read(text,generate:true);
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
    if (!generate || _quotaBlocked || !_pending.add(key)) return null;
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
    if (!allowed || !active() || _quotaBlocked) return;
    final scope = _voiceScope();
    try {
      final result = await _VoiceBridge.current!.call('voiceLines', {'geminiVoiceOptIn':true});
      final ids = result['ids'] as List;
      for (final line in await lines()) {
        if (!active() || !allowed || scope != _voiceScope() || _quotaBlocked) break;
        if (ids.contains(line['id'])) await read(line['ta'], generate:true);
      }
    } catch (_) { /* Unavailable or pre-upgrade bridge. */ }
  }
}

enum SpeechStatus { idle, preparing, playing, failed }
class VoiceOut {
  final status = ValueNotifier(SpeechStatus.idle);
  final clock = Stopwatch();
  final lips = LipSync();
  String spoken = '';
  int durationMs = 0;
  Uint8List? pcm;
  int _epoch = 0;
  VoidCallback? _halt;
  void cancel() {
    _epoch++;
    clock.stop();
    lips.stop();
    status.value = SpeechStatus.idle;
    pcm = null;
    _halt?.call();
    _halt = null;
  }

  Future<bool> say(String text, Future<String> Function(void Function(int)) play,
      VoidCallback stop, {Uint8List? audio}) async {
    final epoch = ++_epoch;
    lips.prepare(text,audio);
    status.value = SpeechStatus.preparing;
    _halt = stop;
    var started = false;
    var success = false;
    try {
      final result = await play((ms) {
        if (epoch != _epoch || started || status.value != SpeechStatus.preparing) return;
        started = true;
        spoken = text;
        durationMs = ms;
        pcm = audio;
        clock..reset()..start();
        lips.start();
        status.value = SpeechStatus.playing;
        VoiceDiagnostics.log('tts_started', {'tier': ms > 0 ? 'clip' : 'approximate'});
      }).timeout(const Duration(seconds: 20));
      success = started && result == 'ended';
    } catch (_) {
      if (epoch == _epoch) stop();
    }
    if (epoch != _epoch) return false;
    clock.stop();
    lips.stop();
    _halt = null;
    pcm = null;
    status.value = success ? SpeechStatus.idle : SpeechStatus.failed;
    VoiceDiagnostics.log(success ? 'tts_ended' : 'tts_failed', {});
    return success;
  }

  Future<String> system(FlutterTts tts, String text, String lang,
      Map<String,String>? voice, void Function(int) start) async {
    if (kIsWeb) return webReply(text, lang, voice?['name'] ?? '', const [], start, false);
    if (lang == 'ta-IN' && voice == null) return 'failed';
    final epoch = _epoch;
    final done = Completer<String>();
    void end(String result) { if (!done.isCompleted) done.complete(result); }
    await tts.setLanguage(lang);
    if (epoch != _epoch) return 'cancelled';
    if (voice != null) await tts.setVoice(voice);
    if (epoch != _epoch) return 'cancelled';
    var began = false;
    tts.setStartHandler(() {
      if (done.isCompleted || epoch != _epoch) return;
      began = true;
      start(0);
    });
    tts.setCompletionHandler(() => end('ended'));
    tts.setCancelHandler(() => end('cancelled'));
    tts.setErrorHandler((_) => end('failed'));
    final timer = Timer(const Duration(milliseconds:1200), () {
      if (!began && !done.isCompleted && epoch == _epoch) {
        end('failed');
        unawaited(tts.stop());
      }
    });
    unawaited(tts.speak(text).then<void>((_) {}, onError: (_) => end('failed')));
    try { return await done.future.timeout(const Duration(seconds:18)); }
    finally { timer.cancel(); }
  }
}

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
      primeWebVoice(companionFlag('silentReplies',true),true);
      final line = (await VoiceBank.lines())[i]['ta'] as String;
      final bytes = await VoiceBank.read(line,audition:voice,generate:true);
      if (!mounted || bytes == null) throw StateError('setup');
      final status = await webReply(line,'ta-IN',voice,bytes,(_){},true);
      result = status=='ended' ? line : 'குரல் கிடைக்கவில்லை';
    } catch (_) {
      result = _quotaBlocked ? _quotaText : 'Bridge அனுமதி, குரல் அமைப்பு மற்றும் இணையத்தைச் சரிபாருங்க.';
    } finally {
      if (mounted) setState(()=>busy=false);
    }
  }
  @override
  Widget build(BuildContext context) {
    const flags = {
      'voiceOutV2':'தமிழ் குரல் • V2', 'liveDefaultOn':'நேரலை எழுத்து முன்னுரிமை',
      'softIdle':'இடைவேளையில் மைக்கைத் தயாராக வைக்கவும்',
      'captureEverywhere':'Android Chrome மைக் சோதனை',
      'silentReplies':'Silent mode-லும் குரல் கேட்க முயலவும்',
      'englishTanglish':'தமிழ்க் குரல் இல்லையெனில் ஆங்கிலக் குரல்',
      'mascotLab':'மஸ்காட் சோதனை', 'vimoLivingMascot':'VIMO • சோதனை ஓவியம்',
    };
    return Scaffold(appBar: AppBar(title: const Text('VIMO • சோதனை')),body:ListView(
      padding:const EdgeInsets.all(16),children:[
        for (final item in flags.entries)
          SwitchListTile(title:Text(item.value),
            value:companionFlag(item.key, const {'silentReplies','liveDefaultOn'}.contains(item.key)),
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
