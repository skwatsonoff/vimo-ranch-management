/// Understanding of spoken milk commands for VIMO's voice milk mode.
///
/// Pure Dart with no app state, so every rule here is unit tested. People
/// speak Tamil, English and Tanglish freely mixed ("மைனா 5 litre add பண்ணு",
/// "Maina add 5 litre", "hey vimo maina ku anju litre podu"), and the phone's
/// recogniser writes the same words in Tamil script or Latin letters. Every
/// word is therefore compared by sound: both scripts reduce to one phonetic
/// key, so "மைனா", "Maina" and "Mayna" are the same cow.
library;

import 'voice_heard_fixes.dart';

const maxMilkLitres = 99.0;

// --- phonetic keys -------------------------------------------------------------

const _consonants = <String, String>{
  'க': 'k',
  'ங': 'n',
  'ச': 's',
  'ஞ': 'n',
  'ட': 't',
  'ண': 'n',
  'த': 't',
  'ந': 'n',
  'ப': 'p',
  'ம': 'm',
  'ய': 'y',
  'ர': 'r',
  'ல': 'l',
  'வ': 'v',
  'ழ': 'l',
  'ள': 'l',
  'ற': 'r',
  'ன': 'n',
  'ஜ': 'j',
  'ஷ': 's',
  'ஸ': 's',
  'ஶ': 's',
  'ஹ': 'h',
};

const _vowels = <String, String>{
  'அ': 'a',
  'ஆ': 'aa',
  'இ': 'i',
  'ஈ': 'ee',
  'உ': 'u',
  'ஊ': 'oo',
  'எ': 'e',
  'ஏ': 'e',
  'ஐ': 'ai',
  'ஒ': 'o',
  'ஓ': 'o',
  'ஔ': 'au',
};

const _signs = <String, String>{
  'ா': 'aa',
  'ி': 'i',
  'ீ': 'ee',
  'ு': 'u',
  'ூ': 'oo',
  'ெ': 'e',
  'ே': 'e',
  'ை': 'ai',
  'ொ': 'o',
  'ோ': 'o',
  'ௌ': 'au',
  '்': '',
};

final _tamilChar = RegExp(r'[஀-௿]');

/// Tamil script to plain Latin letters, by sound. Other text passes through.
String tamilToLatin(String input) {
  if (!_tamilChar.hasMatch(input)) return input;
  // "கௌ" may arrive as ெ + ௗ (two code points) rather than ௌ.
  input = input.replaceAll('\u0BC6\u0BD7', '\u0BCC');
  final out = StringBuffer();
  final chars = input.split('');
  for (int i = 0; i < chars.length; i++) {
    final c = chars[i];
    final consonant = _consonants[c];
    if (consonant != null) {
      out.write(consonant);
      final next = i + 1 < chars.length ? chars[i + 1] : '';
      final sign = _signs[next];
      if (sign != null) {
        out.write(sign);
        i++;
      } else {
        out.write('a'); // inherent vowel
      }
      continue;
    }
    final vowel = _vowels[c];
    if (vowel != null) {
      out.write(vowel);
      continue;
    }
    if (c == 'ஃ' || _signs.containsKey(c)) continue;
    out.write(c);
  }
  return out.toString();
}

/// A spelling-free sound key: "மைனா", "Maina" and "Mayna" all give "maina".
/// Voiced and unvoiced pairs merge (Tamil writes both with one letter), long
/// vowels shorten and doubled letters collapse.
String phoneticKey(String input) {
  var s = tamilToLatin(input.toLowerCase());
  s = s.replaceAll(RegExp(r'[^a-z]'), '');
  const digraphs = [
    ['zh', 'l'],
    ['sh', 's'],
    ['ch', 's'],
    ['th', 't'],
    ['dh', 't'],
    ['ph', 'p'],
    ['bh', 'p'],
    ['kh', 'k'],
    ['gh', 'k'],
    ['ng', 'nk'],
    ['ny', 'n'],
    ['ck', 'k'],
    ['x', 'ks'],
  ];
  for (final d in digraphs) {
    s = s.replaceAll(d[0], d[1]);
  }
  const singles = {
    'b': 'p',
    'd': 't',
    'g': 'k',
    'c': 'k',
    'q': 'k',
    'j': 's',
    'z': 's',
    'f': 'p',
    'w': 'v',
    'y': 'i',
    'h': '',
  };
  final buffer = StringBuffer();
  for (final ch in s.split('')) {
    buffer.write(singles[ch] ?? ch);
  }
  s = buffer
      .toString()
      .replaceAll('ks', 'ts')
      // "Gowri" and "கௌரி": the au sound is written ow, au or ou.
      .replaceAll('au', 'ov')
      .replaceAll('ou', 'ov')
      .replaceAll('ee', 'i')
      .replaceAll('oo', 'u')
      .replaceAll('ae', 'e');
  // Collapse runs of the same letter: "kutti" -> "kuti", "aa" -> "a".
  final collapsed = StringBuffer();
  String last = '';
  for (final ch in s.split('')) {
    if (ch != last) collapsed.write(ch);
    last = ch;
  }
  return collapsed.toString();
}

/// Edit distance between two short strings.
int levenshtein(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  var previous = List<int>.generate(b.length + 1, (i) => i);
  for (int i = 0; i < a.length; i++) {
    final current = List<int>.filled(b.length + 1, 0);
    current[0] = i + 1;
    for (int j = 0; j < b.length; j++) {
      final cost = a[i] == b[j] ? 0 : 1;
      current[j + 1] = [
        current[j] + 1,
        previous[j + 1] + 1,
        previous[j] + cost,
      ].reduce((x, y) => x < y ? x : y);
    }
    previous = current;
  }
  return previous[b.length];
}

/// 1.0 for the same sound, falling towards 0 as the keys differ.
double soundSimilarity(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0;
  final longest = a.length > b.length ? a.length : b.length;
  return 1 - levenshtein(a, b) / longest;
}

// --- tokens --------------------------------------------------------------------

/// Words of an utterance, lower-cased, punctuation removed. Decimal points
/// and fractions between digits survive ("2.5", "1/2").
List<String> voiceTokens(String text) {
  var s = text
      .toLowerCase()
      .replaceAll(RegExp('[\u200b-\u200d\ufeff]'), '')
      .replaceAll('½', ' 1/2 ');
  s = s.replaceAllMapped(
    RegExp(r'(^|[\s(,;])[-−–]\s*(?=[0-9.])'),
    (match) => '${match[1]}minus ',
  );
  s = s.replaceAllMapped(RegExp(r'(\d),(\d)'), (m) => '${m[1]}.${m[2]}');
  // Split digits glued to words: "5litre", "5லிட்டர்", "maina5".
  s = s.replaceAllMapped(RegExp(r'(\d)([^\d\s./])'), (m) => '${m[1]} ${m[2]}');
  s = s.replaceAllMapped(RegExp(r'([^\d\s./])(\d)'), (m) => '${m[1]} ${m[2]}');
  s = s.replaceAll(RegExp(r'''[,!?;:"“”‘’()\[\]{}]'''), ' ');
  s = s.replaceAll(RegExp(r"(?<!\d)\.|\.(?!\d)"), ' ');
  s = s.replaceAll(RegExp(r"'s\b"), '');
  s = s.replaceAll("'", '');
  // Spellings recognisers really write for dairy words ("லேட்டர்").
  return fixHeardTokens(
    s
        .split(RegExp(r'\s+'))
        .map((t) => t.replaceAll('-', '').trim())
        .where((t) => t.isNotEmpty)
        .toList(),
  );
}

// --- words ---------------------------------------------------------------------

const _unitWords = {
  'l',
  'lt',
  'ltr',
  'ltrs',
  'lit',
  'litre',
  'litres',
  'liter',
  'liters',
  'leter',
  'leeter',
  'litter',
  'litters',
  'லிட்டர்',
  'லிட்டர',
  'லீட்டர்',
  'லிட்டரு',
  'லிட்டருக்கு',
  'லி',
  'லிட்',
  'लीटर',
  'लिटर',
};

/// "இருபத்தஞ்சு" 25, "இருவத்திரெண்டு" 22, "முப்பத்தெட்டு" 38: said and
/// written as one word.
Map<String, double> _tensAndUnits() => {
  for (final MapEntry(key: ten, value: tens) in const {
    'இருபத்': 20, 'இருவத்': 20, 'முப்பத்': 30, 'நாற்பத்': 40, 'நாப்பத்': 40,
    'ஐம்பத்': 50, 'அம்பத்': 50,
  }.entries) ...{
    '$tenதி': tens * 1.0,
    '$tenது': tens * 1.0,
    for (final MapEntry(key: unit, value: n) in const {
      'தொன்று': 1, 'தொண்ணு': 1, 'தொன்னு': 1,
      'திரண்டு': 2, 'திரெண்டு': 2, 'தியிரண்டு': 2, 'திமூன்று': 3, 'திமூணு': 3, 'திமூனு': 3,
      'திநான்கு': 4, 'திநாலு': 4, 'தினாலு': 4, 'துநாலு': 4,
      'தைந்து': 5, 'தஞ்சு': 5, 'திஅஞ்சு': 5, 'தியஞ்சு': 5,
      'தாறு': 6, 'தியாறு': 6, 'தேழு': 7, 'தியேழு': 7, 'தெட்டு': 8, 'தியெட்டு': 8,
      'தொன்பது': 9, 'தொம்பது': 9, 'தொம்போது': 9,
    }.entries)
      '$ten$unit': tens + n * 1.0,
  },
};

/// Tamil number words as people say and the recogniser writes them.
final _tamilNumbers = <String, double>{
  ..._tensAndUnits(),
  'ஒன்று': 1,
  'ஒண்ணு': 1,
  'ஒன்னு': 1,
  'ஒரு': 1,
  'இரண்டு': 2,
  'ரெண்டு': 2,
  'ரண்டு': 2,
  'மூன்று': 3,
  'மூணு': 3,
  'மூனு': 3,
  'நான்கு': 4,
  'நாலு': 4,
  'ஐந்து': 5,
  'அஞ்சு': 5,
  'அஞ்ச': 5,
  'ஆறு': 6,
  'ஏழு': 7,
  'எட்டு': 8,
  'ஒன்பது': 9,
  'ஒம்போது': 9,
  'ஒம்பது': 9,
  'பத்து': 10,
  'பதினொன்று': 11,
  'பதினொண்ணு': 11,
  'பதினொன்னு': 11,
  'பன்னிரண்டு': 12,
  'பன்னெண்டு': 12,
  'பதின்மூன்று': 13,
  'பதிமூணு': 13,
  'பதிமூனு': 13,
  'பதினான்கு': 14,
  'பதினாலு': 14,
  'பதினைந்து': 15,
  'பதினஞ்சு': 15,
  'பதினாறு': 16,
  'பதினேழு': 17,
  'பதினெட்டு': 18,
  'பத்தொன்பது': 19,
  'இருபது': 20,
  'இருவது': 20,
  // Tens up to நூறு; "இருபத்தி ஐந்து" joins a ten and a unit.
  'இருபத்தி': 20, 'இருபத்து': 20, 'முப்பது': 30, 'முப்பத்தி': 30,
  'முப்பத்து': 30, 'நாற்பது': 40, 'நாப்பது': 40, 'நாற்பத்தி': 40,
  'ஐம்பது': 50, 'அம்பது': 50, 'ஐம்பத்தி': 50, 'அறுபது': 60, 'அறுபத்தி': 60,
  'எழுபது': 70, 'எழுபத்தி': 70, 'எண்பது': 80, 'எண்பத்தி': 80,
  'தொண்ணூறு': 90, 'தொண்ணூத்தி': 90, 'நூறு': 100,
  // Millilitres are said in hundreds: "ஐநூறு மில்லி".
  'இருநூறு': 200, 'இரநூறு': 200, 'முன்னூறு': 300, 'முந்நூறு': 300,
  'நானூறு': 400, 'ஐநூறு': 500, 'ஐந்நூறு': 500, 'அறுநூறு': 600,
  'எழுநூறு': 700, 'எண்ணூறு': 800, 'எண்ணூத்தி': 800, 'தொள்ளாயிரம்': 900,
  'கால்': .25, 'முக்கால்': .75,
};

/// Latin spellings of Tamil, English and Hindi numbers.
const _latinNumbers = <String, double>{
  // English
  'zero': 0, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5,
  'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10,
  'eleven': 11, 'twelve': 12, 'thirteen': 13, 'fourteen': 14,
  'fifteen': 15, 'sixteen': 16, 'seventeen': 17, 'eighteen': 18,
  'nineteen': 19, 'twenty': 20, 'thirty': 30, 'forty': 40, 'fifty': 50,
  // Tamil in Latin letters (Tanglish)
  'onnu': 1, 'onru': 1, 'ondru': 1, 'oru': 1,
  'rendu': 2, 'randu': 2, 'irandu': 2, 'erandu': 2, 'iranndu': 2,
  'moonu': 3, 'munu': 3, 'moondru': 3, 'moonru': 3,
  'naalu': 4, 'nalu': 4, 'naangu': 4, 'nangu': 4,
  'anju': 5, 'aanju': 5, 'ainthu': 5, 'aindhu': 5,
  'aaru': 6, 'aru': 6,
  'ezhu': 7, 'elu': 7, 'yezhu': 7, 'ezu': 7,
  'ettu': 8, 'yettu': 8,
  'onbathu': 9, 'onbadhu': 9, 'ombodhu': 9, 'ombothu': 9, 'ombadhu': 9,
  'pathu': 10, 'padhu': 10, 'pattu': 10, 'paththu': 10, 'patthu': 10,
  'pathinonnu': 11, 'pannendu': 12, 'pannirendu': 12,
  'pathimoonu': 13, 'pathinaalu': 14, 'pathinanju': 15,
  'pathinaaru': 16, 'pathinezhu': 17, 'pathinettu': 18,
  'irubathu': 20, 'iruvathu': 20, 'irubathi': 20, 'iruvathi': 20,
  'mupathu': 30, 'muppathu': 30, 'muppathi': 30, 'naarpathu': 40,
  'narpathu': 40, 'naapathu': 40, 'aimbathu': 50, 'ambathu': 50,
  'arubathu': 60, 'ezhubathu': 70, 'enbathu': 80, 'thonnooru': 90,
  'nooru': 100, 'hundred': 100, 'sixty': 60, 'seventy': 70, 'eighty': 80,
  'ninety': 90, 'kaal': .25, 'mukkaal': .75, 'mukkal': .75,
  // Hindi in Latin letters
  'ek': 1, 'do': 2, 'teen': 3, 'tin': 3, 'char': 4, 'chaar': 4,
  'paanch': 5, 'panch': 5, 'paach': 5, 'chhe': 6, 'chhah': 6, 'che': 6,
  'saat': 7, 'sat': 7, 'aath': 8, 'aat': 8, 'nau': 9, 'das': 10,
  'gyarah': 11, 'barah': 12, 'pandrah': 15, 'bees': 20,
  'dedh': 1.5, 'derh': 1.5, 'dhai': 2.5, 'dhaai': 2.5, 'adhai': 2.5,
};

/// Hindi in Devanagari.
const _devanagariNumbers = <String, double>{
  'एक': 1,
  'दो': 2,
  'तीन': 3,
  'चार': 4,
  'पांच': 5,
  'पाँच': 5,
  'छह': 6,
  'छः': 6,
  'छे': 6,
  'सात': 7,
  'आठ': 8,
  'नौ': 9,
  'दस': 10,
  'ग्यारह': 11,
  'बारह': 12,
  'पंद्रह': 15,
  'बीस': 20,
  'डेढ़': 1.5,
  'डेढ': 1.5,
  'ढाई': 2.5,
};

/// Words that only add a fraction: "அஞ்சு அரை", "five and a half".
const _halfWords = {'அரை', 'arai', 'ara', 'half', 'haf', 'aadha', 'आधा', '1/2'};
const _quarterWords = {'கால்', 'kaal', 'quarter', 'paav', 'पाव', '1/4'};
const _threeQuarterWords = {'முக்கால்', 'mukkal', 'mukkaal', '3/4'};
const _pointWords = {'point', 'புள்ளி', 'pulli', 'பாயிண்ட்', 'பாய்ண்ட்'};
const _plusHalfWords = {'saadhe', 'sadhe', 'saade', 'साढ़े', 'साढे'};
const _articleWords = {'ஒரு', 'oru', 'a', 'an'};
const _joinWords = {'and', 'n', 'um', 'a', 'மற்றும்', 'அண்ட்', 'aur', 'और'};

/// A thousandth of a litre: "ஐநூறு மில்லி", "500 ml".
const _milliWords = {
  'ml', 'mili', 'milli', 'mill', 'மில்லி', 'மிலி', 'மில்லிலிட்டர்', 'மில்லிலி',
};

/// Words that carry the command but are never part of a cow's name.
const _commandWords = {
  'add', 'pannu', 'pannunga', 'pannidu', 'podu', 'pottu', 'podunga', 'milk',
  'paal', 'paalu', 'entry', 'record', 'enter', 'write', 'save', 'for', 'to',
  'the', 'is', 'of', 'please', 'pls', 'cow', 'maadu', 'maatukku', 'ku', 'kku',
  'ko', 'ke', 'ki', 'ka', 'la', 'le', 'hey', 'hi', 'ok', 'okay', 'now',
  'morning', 'evening', 'kaalai', 'maalai', 'doodh',
  'ஆட்', 'பண்ணு', 'பண்ணுங்க', 'பண்ணிடு', 'போடு', 'போட்டு', 'போடுங்க', 'சேர்',
  'சேர்த்து', 'சேரு', 'சேர்க்கவும்', 'பால்', 'பாலு', 'மாடு', 'மாட்டுக்கு', 'கு',
  'க்கு', 'எழுது', 'இன்னைக்கு', 'இன்று', 'காலை', 'மாலை', 'ஹே', 'ஹாய்', 'ஏய்',
  'ஹேய்', 'दूध', 'गाय', 'को', 'के', 'डालो', 'जोड़ो',
  'sir', 'ஐயா', 'aiya', 'ayya', 'சரியா', 'sariya', 'sollu', 'சொல்லு',
  'innaiku', 'inniki', 'innikku', 'indru', 'inaiku', 'இன்னிக்கு', 'today',
  'total', 'மொத்தம்', 'motham', 'mottham', 'gave', 'from', 'litres', 'i',
  'anna', 'akka', 'அண்ணா', 'அக்கா', 'my', 'we', 'it', 'that', 'this', 'got',
  'enga', 'en', 'oda', 'nu', 'என்று', 'எனக்கு', 'நான்',
  // "கடைசி பதிவை நீக்கு", "ippo potta pathivai azhi", "adha azhichidu"
  'pathivai', 'pathivu', 'pathivugal', 'பதிவை', 'பதிவு', 'kadaisi',
  'kadaisiya', 'கடைசி', 'கடைசியா', 'potta', 'potathai', 'pottathai', 'ippo',
  'எவ்வளவு', 'எவ்ளோ', 'எவ்ளவு', 'எவளவு', 'எத்தனை', 'எத்தன', 'evlo',
  'evvalavu', 'evalavu', 'evlavu', 'ethana', 'ethanai', 'eththana',
  'பாக்கி', 'மிச்சம்', 'மீதி', 'எந்த', 'baaki', 'micham', 'endha', 'entha',
  'adha', 'athai', 'adhai', 'அதை', 'அந்த', 'entry-ஐ', 'last', 'செய்', 'sei',
};

const _yesWords = {
  'yes',
  'yeah',
  'yea',
  'yep',
  'yup',
  'ya',
  'ok',
  'okay',
  'okey',
  'okk',
  'sure',
  'correct',
  'right',
  'confirm',
  'haan',
  'han',
  'haa',
  'ha',
  'ji',
  'theek',
  'thik',
  'sari',
  'seri',
  'saringa',
  'aama',
  'ama',
  'aamaa',
  'aamam',
  'amam',
  'aaama',
  'podu',
  'pottu',
  'pannu',
  'add',
  'ஆமா',
  'ஆமாம்',
  'ஆம்',
  'ஆமாங்க',
  'ஆமாம',
  'சரி',
  'சரிங்க',
  'ஓகே',
  'ஓக்கே',
  'போடு',
  'போட்டு',
  'பண்ணு',
  'ஆட்',
  'கரெக்ட்',
  'எஸ்',
  'யெஸ்',
  'சேர்',
  'சேரு',
  'சேர்த்துடு',
  'சேத்துடு',
  'சேர்த்துக்கோ',
  'சேத்துக்கோ',
  'போட்டுடு',
  'போட்டுக்கோ',
  'போட்டுரு',
  'பண்ணிடு',
  'பண்ணிரு',
  'ஆமாப்பா',
  'சரிப்பா',
  'சரிதான்',
  'அதான்',
  'கரெக்டு',
  'கரெக்டா',
  'serthudu',
  'pottudu',
  'pannidu',
  'हाँ',
  'हां',
  'हा',
  'ठीक',
  'जी',
  'ओके',
};

const _noWords = {
  'no',
  'nope',
  'nah',
  'not',
  'wrong',
  'illa',
  'illai',
  'ille',
  'ilai',
  'venam',
  'vendam',
  'vendaam',
  'venaam',
  'venda',
  'nahi',
  'nahin',
  'galat',
  'thappu',
  'tappu',
  'இல்ல',
  'இல்லை',
  'இல்லே',
  'இல்லீங்க',
  'வேணாம்',
  'வேண்டாம்',
  'வேண்டா',
  'தப்பு',
  'தவறு',
  'நோ',
  'नहीं',
  'नही',
  'ना',
  'गलत',
};

const _cancelWords = {
  'neekku',
  'neeku',
  'nikku',
  'azhi',
  'azhichidu',
  'azhichudu',
  'alichidu',
  'ரத்து',
  'நீக்கவும்',
  'அழிக்கவும்',
  'cancel',
  'undo',
  'delete',
  'remove',
  'erase',
  'கேன்சல்',
  'அழி',
  'அழிச்சிடு',
  'அழிச்சுடு',
  'நீக்கு',
  'நீக்கிடு',
  'நீக்கிரு',
  'நீக்குங்க',
  'நீக்கிடுங்க',
  'நீக்கிவிடு',
  'அழிங்க',
  'அழிச்சிரு',
  'அழிச்சுரு',
  'அழிச்சிடுங்க',
  'அழித்துவிடு',
  'எடுத்துடு',
  'எடுத்துரு',
  'எடுத்திடு',
  'எடுத்திரு',
  'எடுத்துவிடு',
  'எடுத்துடுங்க',
  'தூக்கிடு',
  'தூக்கிரு',
  'டெலீட்',
  'டிலீட்',
  'டெலிட்',
  'ரிமூவ்',
  'eduthudu',
  'eduthuru',
  'thookidu',
  'hatao',
  'हटाओ',
  'mitao',
};

const _finishWords = {
  'finish',
  'finished',
  'done',
  'complete',
  'completed',
  'stop',
  'end',
  'over',
  'bas',
  'khatam',
  'khatm',
  'khattam',
  'pothum',
  'podhum',
  'pothu',
  'niruthu',
  'nirutthu',
  'போதும்',
  'நிறுத்து',
  'நிறுத்திடு',
  'ஸ்டாப்',
  'பினிஷ்',
  'ஃபினிஷ்',
  'கம்ப்ளீட்',
  'खत्म',
  'ख़त्म',
  'बस',
};

/// Also with an ending: "லிட்டரா", "லிட்டர்னு", "லிட்டர்தான்".
bool _isUnit(String token) =>
    _unitWords.contains(token) || token.startsWith('லிட்டர');

/// "X இல்லை Y": the amount after these words replaces the one before.
const _correctionWords = {
  'illa',
  'illai',
  'ille',
  'not',
  'no',
  'thappu',
  'tappu',
  'இல்லை',
  'இல்ல',
  'இல்லே',
  'தப்பு',
  'தவறு',
  'नहीं',
  'नही',
};

/// "2 litre nu maathu", "4 litre என்று மாற்று", "change it to 3".
const _changeWords = {
  'maathu',
  'maaththu',
  'mathu',
  'maatru',
  'change',
  'correct',
  'மாற்று',
  'மாத்து',
  'மாத்திடு',
  'மாற்றவும்',
  'மாத்துங்க',
  'மாத்திடுங்க',
  'மாத்திரு',
  'மாத்தி',
  'மாத்தணும்',
  'மாற்றுங்க',
  'மாற்றிடு',
  'மாற்றிவிடு',
  'திருத்து',
  'திருத்திடு',
  'சேஞ்ச்',
  'maathidu',
  'maathunga',
  'बदलो',
};

/// "எவ்வளவு", "how much": a question about the litres, never an entry.
const _howMuchWords = {
  'evlo', 'evvalavu', 'evalavu', 'evlavu', 'ethana', 'ethanai', 'eththana',
  'எவ்வளவு', 'எவ்ளோ', 'எவ்ளவு', 'எவளவு', 'எத்தனை', 'எத்தன', 'कितना', 'कितने',
};

/// "இன்னும் எந்த மாடு பாக்கி?", "yaaru baaki".
const _leftWords = {'பாக்கி', 'மிச்சம்', 'மீதி', 'baaki', 'baki', 'micham', 'remaining'};

/// The cow gave nothing: "பால் கறக்கல", "பால் தரல", "பால் குடுக்கல".
const _dryKeys = ['karaka', 'karava', 'tarala', 'kutukala', 'kotukala', 'kutukavila', 'kotukavila', 'taravila'];

/// Milk that went to a person: sold, given, bought or taken away.
const _saleWords = {
  'sold',
  'sell',
  'selling',
  'sale',
  'bought',
  'buy',
  'took',
  'taken',
  'kuduthen',
  'koduthen',
  'koduthaen',
  'kuduthaen',
  'kudutthen',
  'kuduthean',
  'vitten',
  'vithen',
  'vittaen',
  'vikkiren',
  'vithaen',
  'vaanginaar',
  'vaanginar',
  'vaangunaaru',
  'vaanginaaru',
  'vaangunaar',
  'vaangitu',
  'vaangittu',
  'vaangikittu',
  'poitaaru',
  'ponaaru',
  'ponaar',
  'கொடுத்தேன்',
  'குடுத்தேன்',
  'கொடுத்தோம்',
  'விற்றேன்',
  'வித்தேன்',
  'விற்பனை',
  'விற்றோம்',
  'வாங்கினார்',
  'வாங்கினாங்க',
  'வாங்கினாள்',
  'வாங்கிட்டு',
  'வாங்கிட்டார்',
  'போனார்',
  'போனாங்க',
  'बेचा',
  'दिया',
  'खरीदा',
};

/// Milk the cow gave or the person milked: never a sale.
const _milkingWords = {
  'milked',
  'karanthen',
  'karandhen',
  'karanthom',
  'kuduthuchu',
  'kuduthaa',
  'koduthuchu',
  'kudutha',
  'kedaichuchu',
  'kidaichathu',
  'கறந்தேன்',
  'கறந்தோம்',
  'கறந்தது',
  'கொடுத்தது',
  'கொடுத்தாள்',
  'குடுத்துச்சு',
  'கொடுத்துச்சு',
  'கிடைத்தது',
  'கிடைச்சது',
  'மாடு',
  'maadu',
  'cow',
};

const _morningWords = {
  'morning',
  'kaalai',
  'kalai',
  'kaalaila',
  'kaalaiyila',
  'kaalaiyil',
  'காலை',
  'காலையில',
  'காலையில்',
  'காலைல',
  'सुबह',
};
const _eveningWords = {
  'evening',
  'night',
  'maalai',
  'malai',
  'maalaila',
  'saayangaalam',
  'sayangalam',
  'raathiri',
  'மாலை',
  'மாலையில்',
  'மாலைல',
  'சாயங்காலம்',
  'ராத்திரி',
  'இரவு',
  'शाम',
  'रात',
};
const _yesterdayWords = {
  'yesterday',
  'netru',
  'nethu',
  'neththu',
  'nethiku',
  'நேற்று',
  'நேத்து',
  'नेत्रु',
  'कल',
};

/// Every way a Tamil number is said as one word: "அஞ்சு", "ரெண்டரை" 2.5,
/// "மூணேகால்" 3.25, "அஞ்சேமுக்கால்" 5.75, "அஞ்சே", "ஏழுன்னு", "அஞ்சுலிட்டர்".
final _tamilNumberForms = <String, double>{
  for (final MapEntry(key: word, :value) in _tamilNumbers.entries)
    if ((word.endsWith('ு') ? word.substring(0, word.length - 1) : word)
        case final stem) ...{
      for (final unit in const ['லிட்டர்', 'லி']) ...{
        '$word$unit': value,
        '$stem$unit': value,
      },
      if (value % 1 == 0) ...{
        '$stemரை': value + .5,
        '$stemே': value,
        '$stemேகால்': value + .25,
        '$stemேமுக்கால்': value + .75,
        for (final end in const ['னு', 'ன்னு', 'தான்']) '$word$end': value,
      },
    },
  ..._tamilNumbers,
};

double? _tamilNumber(String token) => _tamilNumberForms[token];

/// "பன்னெண்டா மாத்து": the number the entry is to be changed to.
double? _changedTo(String token) => token.length > 2 && token.endsWith('ா')
    ? _tamilNumbers['${token.substring(0, token.length - 1)}ு']
    : null;

/// Tanglish "moone kaal", "anje mukkaal": only with a fraction after it.
double? _latinBeforeFraction(String token) => token.length > 3 && token.endsWith('e')
    ? _latinNumbers['${token.substring(0, token.length - 1)}u']
    : null;

/// Latin Tanglish fused half: "rendara", "anjarai", "onnara".
double? _latinFusedHalf(String token) {
  for (final suffix in const ['arai', 'ara', 'rai']) {
    if (!token.endsWith(suffix) || token.length <= suffix.length + 1) continue;
    final stem = token.substring(0, token.length - suffix.length);
    for (final entry in _latinNumbers.entries) {
      final word = entry.key;
      if (word.length < 3) continue;
      final trimmed = word.endsWith('u')
          ? word.substring(0, word.length - 1)
          : word;
      if (stem == word || stem == trimmed) return entry.value + .5;
    }
  }
  return null;
}

double? _numberValue(String token) {
  final digits = double.tryParse(token);
  if (digits != null && digits.isFinite) return digits;
  return _tamilNumber(token) ??
      _latinNumbers[token] ??
      _devanagariNumbers[token] ??
      _latinFusedHalf(token);
}

double? _fractionValue(String token) {
  if (_halfWords.contains(token)) return .5;
  if (_quarterWords.contains(token)) return .25;
  if (_threeQuarterWords.contains(token)) return .75;
  return null;
}

class _NumberHit {
  double value;
  final int start;
  int end;
  final bool article;
  _NumberHit(this.value, this.start, this.end, {this.article = false});
}

/// The litres spoken in [tokens] (ignoring [skip], the cow name), and whether
/// the sentence corrects an earlier amount.
({double? value, bool correction}) readLitres(
  List<String> tokens, {
  Set<int> skip = const {},
}) {
  final hits = <_NumberHit>[];
  final change = _anyWord(tokens, _changeWords);
  bool plusHalfNext = false;
  for (int i = 0; i < tokens.length; i++) {
    if (skip.contains(i)) continue;
    final t = tokens[i];
    if (_plusHalfWords.contains(t)) {
      plusHalfNext = true;
      continue;
    }
    final last = hits.isEmpty ? null : hits.last;
    // Only joining words between the last number and this one:
    // "five and a half", "அஞ்சு அரை".
    var adjacent = last != null && last.end < i;
    if (last != null) {
      for (int k = last.end + 1; k < i; k++) {
        if (!_joinWords.contains(tokens[k])) adjacent = false;
      }
    }
    // "five point five", "அஞ்சு புள்ளி அஞ்சு"
    if (_pointWords.contains(t) && last != null && last.end == i - 1) {
      if (i + 1 < tokens.length) {
        final next = _numberValue(tokens[i + 1]);
        if (next != null && next >= 0 && next < 10 && next % 1 == 0) {
          last.value = last.value.floorToDouble() + next / 10;
          last.end = i + 1;
          i++;
          continue;
        }
      }
    }
    final fraction = _fractionValue(t);
    if (fraction != null) {
      if (adjacent && last != null && last.value % 1 == 0) {
        last.value += fraction;
        last.end = i;
      } else if (last != null &&
          last.value % 1 == 0 &&
          last.end == i - 2 &&
          _isUnit(tokens[i - 1]) &&
          (i + 1 == tokens.length || !_isUnit(tokens[i + 1]))) {
        // "நாலு லிட்டர் அரை": four and a half.
        last.value += fraction;
      } else {
        hits.add(_NumberHit(fraction, i, i));
      }
      continue;
    }
    final value = _numberValue(t) ??
        (change ? _changedTo(t) : null) ??
        (i + 1 < tokens.length && _fractionValue(tokens[i + 1]) != null
            ? _latinBeforeFraction(t)
            : null);
    if (value == null) continue;
    // "500 ml", "அஞ்சு லிட்டர் இருநூறு மில்லி"
    if (i + 1 < tokens.length && _milliWords.contains(tokens[i + 1])) {
      final more = last != null && last.value % 1 == 0 && value < 1000 && last.end >= i - 2;
      if (more) {
        last.value += value / 1000;
        last.end = i + 1;
      } else {
        hits.add(_NumberHit(value / 1000, i, i + 1));
      }
      i++;
      continue;
    }
    // "twenty two"
    if (adjacent &&
        last != null &&
        last.value >= 20 &&
        last.value % 10 == 0 &&
        value < 10 &&
        last.end == i - 1) {
      last.value += value;
      last.end = i;
      continue;
    }
    hits.add(
      _NumberHit(
        value + (plusHalfNext ? .5 : 0),
        i,
        i,
        article: _articleWords.contains(t),
      ),
    );
    plusHalfNext = false;
  }
  if (hits.isEmpty) return (value: null, correction: change);
  // "ஒரு அஞ்சு லிட்டர்" means "about five litres": the article is not a number.
  final real = hits.where((h) => !h.article).toList();
  final pool = real.isEmpty ? hits : real;
  // "5 இல்லை 9 லிட்டர்", "9 illa 10 litre", "not 1, 9 litres": the number
  // after the "no" is the right one.
  for (int k = 0; k + 1 < pool.length; k++) {
    for (int t = pool[k].end + 1; t < pool[k + 1].start; t++) {
      if (_correctionWords.contains(tokens[t])) {
        return (value: pool[k + 1].value, correction: true);
      }
    }
  }
  if (pool.length > 1 && pool.first.start > 0) {
    final before = tokens[pool.first.start - 1];
    if (before == 'not' || before == 'no') {
      return (value: pool[1].value, correction: true);
    }
  }
  // "இல்ல, ஏழு லிட்டர்", "தப்பு ஏழு": what was written before was wrong.
  if (tokens.take(pool.first.start).any(_correctionWords.contains)) {
    return (value: pool.last.value, correction: true);
  }
  for (final hit in pool) {
    final next = hit.end + 1;
    if (next < tokens.length && _isUnit(tokens[next])) {
      return (value: hit.value, correction: change);
    }
  }
  return (value: pool.last.value, correction: change);
}

/// The litres spoken in [tokens], ignoring tokens in [skip] (the cow name).
double? extractLitres(List<String> tokens, {Set<int> skip = const {}}) =>
    readLitres(tokens, skip: skip).value;

const _quantityChoiceWords = {'or', 'அல்லது', 'இல்லையா'};

double? _quantityOption(String word) {
  if (word.endsWith('ா')) {
    final stem = word.substring(0, word.length - 1);
    return _tamilNumbers['$stemு'] ?? _tamilNumbers[stem];
  }
  return _numberValue(word);
}

List<double> _quantityOptions(List<String> words, Set<int> skip) {
  // "அரை லிட்டர் கம்மியா அஞ்சு லிட்டர்": two amounts, one cow. Asked, never
  // guessed, unless the sentence says which one is right.
  if (!words.any((w) => _correctionWords.contains(w) || _changeWords.contains(w))) {
    final amounts = <double>{};
    var from = 0;
    for (var i = 0; i < words.length; i++) {
      if (!_isUnit(words[i])) continue;
      final value = readLitres(
        words.sublist(from, i + 1),
        skip: {for (final s in skip) if (s >= from) s - from},
      ).value;
      if (value != null && value > 0 && value <= maxMilkLitres) amounts.add(value);
      from = i + 1;
    }
    if (amounts.length > 1) return amounts.toList(growable: false);
  }
  final hasSeparator = words.any(_quantityChoiceWords.contains);
  final suffixes = words.where((word) => word.endsWith('ா')).length;
  if (!hasSeparator && suffixes < 2) return const [];
  final options = <double>{};
  for (var i = 0; i < words.length; i++) {
    if (skip.contains(i) || (!hasSeparator && !words[i].endsWith('ா'))) {
      continue;
    }
    final option = _quantityOption(words[i]);
    if (option != null && option > 0 && option <= maxMilkLitres) {
      options.add(option);
    }
  }
  return options.length > 1 ? options.toList(growable: false) : const [];
}

// --- cows ----------------------------------------------------------------------

/// One cow the utterance may name, with how sure the match is (0..1).
/// A second cow that sounds this close to a name that was not said exactly
/// as registered is asked about ("செவ்வாளாவா செவலையா?"). Maina/Meena (.80)
/// stay distinct; Sevvala/Sevvalai (.86) are asked. Tune with real data.
const cowRivalScore = .85;

class CowGuess {
  final String name;
  final double score;
  final Set<int> tokens;
  const CowGuess(this.name, this.score, this.tokens);

  @override
  String toString() => '$name (${score.toStringAsFixed(2)})';
}

/// Case endings Tamil and Hindi put on a name: மைனாக்கு, மைனாவுக்கு, maina ko.
const _caseSuffixKeys = [
  'vuku',
  'uku',
  'iku',
  'ku',
  'kita',
  'kite',
  'vota',
  'ota',
  'vote',
  'ote',
  'vai',
  'ai',
  'ke',
  'ko',
  'ka',
  'vu',
];

double _nameScore(String candidateKey, String nameKey) {
  if (candidateKey.isEmpty || nameKey.isEmpty) return 0;
  if (candidateKey == nameKey) return 1;
  // Very short names must match exactly: "A1" is not "ah".
  if (nameKey.length <= 2) return 0;
  var best = soundSimilarity(candidateKey, nameKey);
  for (final suffix in _caseSuffixKeys) {
    if (candidateKey.endsWith(suffix) &&
        candidateKey.length - suffix.length >= 3) {
      final stem = candidateKey.substring(
        0,
        candidateKey.length - suffix.length,
      );
      final score = stem == nameKey
          ? .97
          : soundSimilarity(stem, nameKey) * .98;
      if (score > best) best = score;
    }
  }
  // A suffix the list does not know: "mainavukitta".
  if (candidateKey.startsWith(nameKey) &&
      nameKey.length >= 3 &&
      candidateKey.length - nameKey.length <= 5) {
    best = best < .92 ? .92 : best;
  }
  return best;
}

/// Every cow in [cows] scored against the words of the utterance, best first.
/// [aliases] adds other spellings of a cow's name (its Tamil or English
/// name); a match on any of them names the cow itself.
List<CowGuess> guessCows(
  List<String> tokens,
  List<String> cows, {
  Map<String, List<String>> aliases = const {},
}) {
  final guesses = <CowGuess>[];
  bool functionWord(String t) =>
      _commandWords.contains(t) ||
      _unitWords.contains(t) ||
      _yesWords.contains(t) ||
      _noWords.contains(t) ||
      _cancelWords.contains(t) ||
      _finishWords.contains(t) ||
      _halfWords.contains(t) ||
      _pointWords.contains(t) ||
      _numberValue(t) != null;
  final rawText = ' ${tokens.join(' ')} ';
  (double, Set<int>) scoreSpelling(String name) {
    final nameTokens = voiceTokens(name);
    final nameDigits = nameTokens.where((t) => double.tryParse(t) != null);
    final nameKey = phoneticKey(name);
    double best = 0;
    Set<int> bestSpan = {};
    // Exact words, as written: "Lakshmi 2" said in English.
    final lower = nameTokens.join(' ');
    if (lower.isNotEmpty && rawText.contains(' $lower ')) {
      final start = _indexOfSequence(tokens, nameTokens);
      if (start >= 0) {
        best = 1;
        bestSpan = {for (int k = 0; k < nameTokens.length; k++) start + k};
      }
    }
    if (best < 1 && nameKey.isNotEmpty) {
      final width = nameTokens.length.clamp(1, 3) + 1;
      for (int i = 0; i < tokens.length; i++) {
        if (functionWord(tokens[i])) continue;
        final keyBuffer = StringBuffer();
        for (int n = 0; n < width && i + n < tokens.length; n++) {
          final t = tokens[i + n];
          if (functionWord(t)) break;
          keyBuffer.write(phoneticKey(t));
          var score = _nameScore(keyBuffer.toString(), nameKey);
          // A two-word span must earn it: joining helps split names only.
          if (n > 0) score *= .98;
          // Only the name as written is certain: a sound-alike stays just
          // below, so a second cow that also sounds right gets asked about.
          if (score >= 1) score = .995;
          final span = {for (int k = 0; k <= n; k++) i + k};
          if (nameDigits.isNotEmpty) {
            // "Cow 2": the number must be said right after the name.
            final after = i + n + 1;
            if (after < tokens.length && nameDigits.contains(tokens[after])) {
              span.add(after);
            } else {
              score *= .7;
            }
          }
          if (score > best) {
            best = score;
            bestSpan = span;
          }
        }
      }
    }
    return (best, bestSpan);
  }

  for (final cow in cows) {
    final name = cow.trim();
    if (name.isEmpty) continue;
    double best = 0;
    Set<int> span = {};
    for (final spelling in {name, ...?aliases[cow]}) {
      if (spelling.trim().isEmpty) continue;
      final (score, tokensUsed) = scoreSpelling(spelling.trim());
      if (score > best) {
        best = score;
        span = tokensUsed;
      }
    }
    if (best > 0) guesses.add(CowGuess(name, best, span));
  }
  guesses.sort((a, b) => b.score.compareTo(a.score));
  return guesses;
}

int _indexOfSequence(List<String> tokens, List<String> sequence) {
  if (sequence.isEmpty) return -1;
  for (int i = 0; i + sequence.length <= tokens.length; i++) {
    var all = true;
    for (int k = 0; k < sequence.length; k++) {
      if (tokens[i + k] != sequence[k]) {
        all = false;
        break;
      }
    }
    if (all) return i;
  }
  return -1;
}

// --- the command ---------------------------------------------------------------

/// How sure a cow match must be to add without asking.
const double cowSureScore = .8;

/// Below this a word is not taken as a cow at all.
const double cowMaybeScore = .62;

/// Wake word keys: "Vimo", "Hey Vimo", "விமோ", "வீமோ", "Bimo".
bool _isWakeKey(String key) {
  if (key.length < 3 || key.length > 6) return false;
  if (!(key.startsWith('v') || key.startsWith('p'))) return false;
  return levenshtein(key, 'vimo') <= 1;
}

/// Index of the wake word ("Vimo") in [tokens], or -1. Also finds it split by
/// the recogniser ("v mo", "we mo").
int findWakeWord(List<String> tokens) {
  for (int i = 0; i < tokens.length; i++) {
    final key = phoneticKey(tokens[i]);
    if (_isWakeKey(key)) return i;
    if (i + 1 < tokens.length && tokens[i].length <= 3) {
      final joined = key + phoneticKey(tokens[i + 1]);
      if (_isWakeKey(joined)) return i + 1;
    }
  }
  return -1;
}

bool _anyWord(List<String> tokens, Set<String> words) =>
    tokens.any(words.contains);

bool _saysFinish(List<String> tokens) {
  if (_anyWord(tokens, _finishWords)) return true;
  final text = tokens.join(' ');
  if (text.contains('that all') ||
      text.contains('thats all') ||
      text.contains('ho gaya') ||
      text.contains('हो गया')) {
    return true;
  }
  for (final t in tokens) {
    final key = phoneticKey(t);
    // முடிஞ்சு, முடிஞ்சது, முடிச்சிட்டேன், முடிந்தது, mudinchu, mudichitten…
    // ("முடியல" = "I can't" stays out: the next sound must be n or s.)
    if (key.length >= 5 &&
        key.startsWith('muti') &&
        (key[4] == 'n' || key[4] == 's' || key[4] == 't')) {
      return true;
    }
    if (key.startsWith('pinis') || key == 'stop' || key == 'stap') return true;
  }
  return false;
}

/// Everything VIMO understood in one spoken sentence.
class VoiceCommand {
  final String text;
  final List<String> tokens;

  /// The sentence contained "Vimo".
  final bool wake;

  /// Words after the wake word (all words when there was none).
  final List<String> rest;
  final List<CowGuess> cows;
  final double? litres;
  final List<double> quantityOptions;
  final bool invalidQuantity;
  final bool yes;
  final bool no;
  final bool cancel;
  final bool finish;

  /// The milk went to a person (sold or given): not a milking entry.
  final bool sale;

  /// "5 இல்லை 9 லிட்டர்": corrects the amount just said or saved.
  final bool correction;

  /// "கண்மணி இல்ல லட்சுமி": the cow it was not; [cow] is the right one.
  final String? notCow;

  /// "விற்றேன்", "sold": said to be a sale, not only read as one from a name
  /// like "முருகனுக்கு".
  final bool saleSaid;

  /// "எவ்வளவு?": asks for the litres.
  final bool howMuch;

  /// "எந்த மாடு பாக்கி?": asks which cows have no milk yet.
  final bool whoIsLeft;

  /// "கருப்பி பால் கறக்கல": this cow gave nothing.
  final bool noMilk;

  /// "Morning" or "Evening" when the sentence says which milking.
  final String? session;

  /// The sentence is about yesterday ("நேற்று", "nethu").
  final bool yesterday;

  const VoiceCommand({
    required this.text,
    required this.tokens,
    required this.wake,
    required this.rest,
    required this.cows,
    required this.litres,
    this.quantityOptions = const [],
    this.invalidQuantity = false,
    required this.yes,
    required this.no,
    required this.cancel,
    required this.finish,
    this.sale = false,
    this.correction = false,
    this.notCow,
    this.saleSaid = false,
    this.howMuch = false,
    this.whoIsLeft = false,
    this.noMilk = false,
    this.session,
    this.yesterday = false,
  });

  CowGuess? get cow =>
      cows.isNotEmpty && cows.first.score >= cowMaybeScore ? cows.first : null;

  /// The best cow is clear of every other: no second cow sounds as close.
  bool get cowIsClear {
    final best = cow;
    if (best == null) return false;
    if (cows.length < 2) return true;
    if (cows[1].score < cowMaybeScore) return true;
    // "செவ்வாள" when the ranch has செவ்வாளா and செவலை: both sound right,
    // so VIMO asks instead of choosing one silently.
    if (best.score < 1 && cows[1].score >= cowRivalScore) return false;
    return best.score - cows[1].score >= .08;
  }

  bool get cowIsSure => cow != null && cow!.score >= cowSureScore && cowIsClear;

  /// Cows that sound alike enough to ask which one was meant.
  List<String> get closeCows {
    final best = cow;
    if (best == null) return const [];
    return cows
        .where(
          (c) =>
              c.score >= cowMaybeScore &&
              (best.score - c.score < .08 ||
                  (best.score < 1 && c.score >= cowRivalScore)),
        )
        .map((c) => c.name)
        .take(3)
        .toList();
  }

  bool get hasEntryData =>
      cow != null ||
      litres != null ||
      quantityOptions.isNotEmpty ||
      invalidQuantity;

  bool get hasMilkUnit => rest.any(_isUnit);

  /// Words that are no amount, no command and no cow, like the name of an
  /// animal VIMO does not know.
  bool get hasOtherWords {
    final cowWords = cow?.tokens ?? const <int>{};
    for (var i = 0; i < rest.length; i++) {
      final w = rest[i];
      if (cowWords.contains(i) || w.length < 3 || _isUnit(w)) continue;
      if (_numberValue(w) != null || _fractionValue(w) != null || _changedTo(w) != null) continue;
      if (_otherwiseKnown.any((words) => words.contains(w))) continue;
      return true;
    }
    return false;
  }

  /// Nothing useful at all: only filler or noise.
  bool get isEmpty =>
      !hasEntryData && !yes && !no && !cancel && !finish && rest.isEmpty;

  /// How much this reading of the sentence understood, to pick the best of
  /// the recogniser's alternatives.
  double get information =>
      (cow == null ? 0 : 2 + cow!.score) +
      (litres == null && quantityOptions.isEmpty ? 0 : 2) +
      (finish ? 1.5 : 0) +
      (yes || no ? 1 : 0) +
      (wake ? .5 : 0);
}

const _otherwiseKnown = [
  _milliWords, _pointWords, _plusHalfWords, _articleWords, _joinWords,
  _commandWords, _yesWords, _noWords, _cancelWords, _finishWords,
  _changeWords, _milkingWords, _morningWords, _eveningWords, _yesterdayWords,
];

/// Reads one spoken sentence against the ranch's [cows].
VoiceCommand parseVoiceCommand(
  String text,
  List<String> cows, {
  Map<String, List<String>> aliases = const {},
}) {
  final tokens = voiceTokens(text);
  final wakeAt = findWakeWord(tokens);
  // "கண்மணி அஞ்சு லிட்டர், விமோ": the name can also come last.
  final rest = wakeAt < 0
      ? tokens
      : wakeAt == tokens.length - 1
      ? tokens.sublist(0, wakeAt)
      : tokens.sublist(wakeAt + 1);
  // Greeting words around the wake word are not commands.
  final words = rest
      .where(
        (t) => !const {
          'hey',
          'hi',
          'hai',
          'ஹே',
          'ஹாய்',
          'ஏய்',
          'ஹேய்',
        }.contains(t),
      )
      .toList();
  final corrected = _correctedCow(words, cows, aliases);
  final guesses = corrected?.right ?? guessCows(words, cows, aliases: aliases);
  final best = guesses.isNotEmpty && guesses.first.score >= cowMaybeScore
      ? guesses.first
      : null;
  final skip = best?.tokens ?? const <int>{};
  final reading = readLitres(words, skip: skip);
  final litres = reading.value;
  final quantityOptions = _quantityOptions(words, skip);
  final negative = words.indexOf('minus');
  final invalidQuantity =
      (negative >= 0 &&
          negative + 1 < words.length &&
          _numberValue(words[negative + 1]) != null) ||
      (litres != null && (litres <= 0 || litres > maxMilkLitres));
  final valid = !invalidQuantity && quantityOptions.isEmpty ? litres : null;
  final sureCow = best != null && best.score >= cowSureScore;
  // Milk to a person, not from a cow: a sale word ("விற்றேன்", "kuduthen",
  // "bought", "gave … to"), or a name with "-க்கு"/"kitta" that is no cow.
  final milking = _anyWord(words, _milkingWords);
  bool gaveToPerson() {
    for (int i = 0; i < words.length; i++) {
      if (words[i] != 'gave' && words[i] != 'give') continue;
      // "I gave Ravi 2 litres", "gave 5 litres to Mani"; "Lakshmi gave 8
      // litres" is the cow giving milk.
      if (i > 0 && const {'i', 'we', 'naan', 'நான்'}.contains(words[i - 1])) {
        return true;
      }
      if (words.contains('to')) return true;
      final next = i + 1 < words.length ? words[i + 1] : '';
      if (next.isNotEmpty &&
          _numberValue(next) == null &&
          !_commandWords.contains(next) &&
          !sureCow) {
        return true;
      }
    }
    return false;
  }

  final saleWord =
      _anyWord(words, _saleWords) ||
      gaveToPerson() ||
      (words.contains('got') && !sureCow);
  final aboutMilk = litres != null ||
      words.any((w) => _isUnit(w) || const {'பால்', 'பாலு', 'paal', 'paalu', 'milk', 'दूध'}.contains(w));
  final toPerson =
      !sureCow &&
      !milking &&
      aboutMilk &&
      words.any((w) {
        if (_commandWords.contains(w) ||
            _numberValue(w) != null ||
            _cancelWords.contains(w) ||
            _yesWords.contains(w) ||
            _noWords.contains(w) ||
            _notAPerson.contains(w)) {
          return false;
        }
        if (w == 'kitta' || w == 'கிட்ட' || w == 'கிட்டே') return true;
        final key = phoneticKey(w);
        return key.length > 3 &&
            (key.endsWith('ku') || key.endsWith('kita')) &&
            !_isUnit(w);
      });
  final sale =
      !milking && (saleWord || toPerson) || (milking && saleWord && !sureCow);
  return VoiceCommand(
    text: text.trim(),
    tokens: tokens,
    wake: wakeAt >= 0,
    rest: words,
    cows: guesses,
    litres: valid,
    quantityOptions: quantityOptions,
    invalidQuantity: invalidQuantity,
    yes: _anyWord(words, _yesWords),
    no: _anyWord(words, _noWords),
    cancel: _anyWord(words, _cancelWords),
    finish: _saysFinish(words),
    sale: sale,
    correction: reading.correction,
    notCow: corrected?.wrong,
    saleSaid: saleWord,
    whoIsLeft: litres == null && _anyWord(words, _leftWords),
    howMuch: litres == null && quantityOptions.isEmpty &&
        (_anyWord(words, _howMuchWords) || words.join(' ').contains('how much')),
    noMilk: litres == null && quantityOptions.isEmpty && _saysNoMilk(words),
    session: _anyWord(words, _morningWords)
        ? 'Morning'
        : _anyWord(words, _eveningWords)
        ? 'Evening'
        : null,
    yesterday: _anyWord(words, _yesterdayWords),
  );
}

/// Words ending in "-க்கு" that are no person.
const _notAPerson = {
  'நாளைக்கு', 'நாளைக்கி', 'நேத்திக்கு', 'நேத்தைக்கு', 'எதுக்கு', 'அதுக்கு',
  'இதுக்கு', 'உனக்கு', 'உங்களுக்கு', 'நமக்கு', 'எத்தனைக்கு', 'வரைக்கும்',
  'இதுவரைக்கும்', 'naalaiku', 'edhuku', 'adhuku', 'idhuku', 'unaku',
};

bool _saysNoMilk(List<String> words) {
  for (var i = 0; i < words.length; i++) {
    final key = phoneticKey(words[i]);
    if (_dryKeys.any(key.startsWith) && (key.contains('la') || key.contains('ila'))) return true;
    if (const {'பால்', 'பாலு', 'paal', 'paalu', 'milk'}.contains(words[i]) &&
        i + 1 < words.length &&
        const {'இல்ல', 'இல்லை', 'இல்லே', 'illa', 'illai', 'வரல', 'வரலை', 'varala'}.contains(words[i + 1])) {
      return true;
    }
  }
  return false;
}

/// "கண்மணி இல்ல லட்சுமி", "கண்மணி பேரு தப்பு லட்சுமி": two different sure
/// cows around a "no". The one after it is meant.
({String wrong, List<CowGuess> right})? _correctedCow(
  List<String> words,
  List<String> cows,
  Map<String, List<String>> aliases,
) {
  for (var i = 1; i < words.length - 1; i++) {
    if (!_correctionWords.contains(words[i])) continue;
    final left = guessCows(words.sublist(0, i), cows, aliases: aliases);
    final right = guessCows(words.sublist(i + 1), cows, aliases: aliases);
    if (left.isEmpty || right.isEmpty) continue;
    if (left.first.score < cowSureScore || right.first.score < cowSureScore) continue;
    if (left.first.name == right.first.name) continue;
    return (
      wrong: left.first.name,
      right: [
        for (final g in right)
          if (g.name != left.first.name)
            CowGuess(g.name, g.score, {for (final t in g.tokens) t + i + 1}),
      ],
    );
  }
  return null;
}

/// The parts of a sentence that names several cows in one breath ("கண்மணி 5
/// லிட்டர் லட்சுமி 6 லிட்டர்"), or both milkings of one cow ("காலையில 5
/// சாயங்காலம் 4"). One part when there is nothing to divide.
List<String> _oneBreath(String text, List<String> cows, Map<String, List<String>> aliases) {
  final tokens = voiceTokens(text);
  if (tokens.any((t) =>
      _correctionWords.contains(t) || _changeWords.contains(t) || _quantityChoiceWords.contains(t))) {
    return [text];
  }
  bool number(String t) =>
      !_articleWords.contains(t) && (_numberValue(t) ?? _fractionValue(t)) != null;
  bool amount(String t) =>
      number(t) || _isUnit(t) || _milliWords.contains(t) || _pointWords.contains(t);
  bool cowAt(int i) {
    final end = i + 3 < tokens.length ? i + 3 : tokens.length;
    final g = guessCows(tokens.sublist(i, end), cows, aliases: aliases).firstOrNull;
    return g != null && g.score >= cowSureScore && g.tokens.contains(0);
  }

  bool time(String t) => _morningWords.contains(t) || _eveningWords.contains(t);

  final parts = <List<String>>[[]];
  var cow = false, litres = false, litresFirst = false;
  void next([List<String> begin = const []]) {
    parts.add([...begin]);
    litres = litresFirst = false;
    cow = begin.isNotEmpty;
  }

  for (var i = 0; i < tokens.length; i++) {
    final t = tokens[i];
    final named = !amount(t) && cowAt(i);
    if (cow && litres) {
      if (named) {
        next();
      } else if (litresFirst && number(t) && !amount(tokens[i - 1])) {
        next(); // "5 லிட்டர் கண்மணி 6 லிட்டர் லட்சுமி"
      } else if (time(t) && i + 1 < tokens.length && cowAt(i + 1)) {
        next(); // "… சாயங்காலம் லட்சுமி 6": the time belongs to that cow.
      } else if (time(t) && tokens.skip(i + 1).any(number)) {
        final same = guessCows(parts.last, cows, aliases: aliases).first.name;
        next([same]); // "… சாயங்காலம் 4": the same cow's other milking.
      }
    }
    if (number(t)) {
      litres = true;
      litresFirst |= !cow;
    }
    cow |= named;
    parts.last.add(t);
  }
  return parts.length < 2 ? [text] : [for (final p in parts) p.join(' ')];
}

final _milkBatchPunctuation = RegExp(r'(?<!\d),|,(?!\d)|[;\n]');
final _milkBatchConjunction = RegExp(
  r'\s+(?:and|மற்றும்|அப்புறம்)\s+',
  caseSensitive: false,
);

/// Null is a single utterance. An empty list is a multi-cow request with a
/// clause that needs to be repeated, so no subset is silently recorded.
List<VoiceCommand>? parseMilkBatch(
  String text,
  List<String> cows, {
  Map<String, List<String>> aliases = const {},
}) {
  final punctuated = _milkBatchPunctuation.hasMatch(text);
  final parts = [
    for (final part in text.split(punctuated ? _milkBatchPunctuation : _milkBatchConjunction))
      if (part.trim().isNotEmpty) ..._oneBreath(part, cows, aliases),
  ];
  if (parts.length < 2) return null;
  if (parts.length > 20) return const [];
  var commands = [
    for (final part in parts) parseVoiceCommand(part, cows, aliases: aliases),
  ];
  // "நேத்து காலையில கண்மணி 5, லட்சுமி 6": the day and the milking said once
  // are meant for all.
  final first = commands.first;
  if ((first.session != null || first.yesterday) &&
      commands.skip(1).every((c) => c.session == null && !c.yesterday)) {
    final when = [
      if (first.yesterday) 'நேத்து',
      if (first.session != null) first.session == 'Morning' ? 'காலை' : 'மாலை',
    ].join(' ');
    commands = [
      first,
      for (final part in parts.skip(1))
        parseVoiceCommand('$when $part', cows, aliases: aliases),
    ];
  }
  final names = {for (final command in commands) ?command.cow?.name};
  final quantities = commands.where(
    (command) =>
        command.litres != null ||
        command.quantityOptions.isNotEmpty ||
        command.invalidQuantity,
  );
  // Both milkings of one cow.
  final both = names.length == 1 &&
      commands.length == 2 &&
      {for (final c in commands) c.session}.length == 2 &&
      commands.every((c) => c.session != null);
  if (names.length < 2 &&
      !both &&
      (!punctuated || names.isEmpty || quantities.length < 2)) {
    return null;
  }
  if ((names.length != commands.length && !both) ||
      commands.any((c) => !c.cowIsSure || c.litres == null || c.sale)) {
    return const [];
  }
  return commands;
}

/// The best reading among the recogniser's alternatives for one sentence.
VoiceCommand bestVoiceCommand(
  List<String> alternatives,
  List<String> cows, {
  Map<String, List<String>> aliases = const {},
}) {
  VoiceCommand? best;
  for (final text in alternatives) {
    if (text.trim().isEmpty) continue;
    final command = parseVoiceCommand(text, cows, aliases: aliases);
    if (best == null || command.information > best.information + .01) {
      best = command;
    }
  }
  return best ?? parseVoiceCommand('', cows);
}

// --- answering "which cow?" -------------------------------------------------------

/// The answer to "செவ்வாளா Chevalaவா?": the offered cow the words pick.
class OfferedCowPick {
  /// The chosen cow, as registered.
  final String cow;

  /// Its place among the offered cows, from 0.
  final int index;

  /// How it was picked: 'name' (said exactly as registered), 'ordinal'
  /// ("first", "ரெண்டாவது", "last") or 'number' (a bare "1" or "ரெண்டு").
  final String how;

  /// The sentence read with only that cow possible: the cow is sure, and a
  /// quantity said with it ("first one, 5 litres") is kept.
  final VoiceCommand command;

  const OfferedCowPick(this.cow, this.index, this.how, this.command);

  @override
  String toString() => 'OfferedCowPick($cow, #$index, $how)';
}

/// Endings a Tamil speaker adds when echoing an offered name back:
/// "செவ்வாளா" for "செவ்வாளா Chevalaவா?", "செவ்வாள் தான்", "மைனாக்கு".
const _echoEndings = [
  '்',
  'ா',
  'ஆ',
  'வா',
  'யா',
  'தான்',
  'ை',
  'க்கு',
  'ுக்கு',
  'வுக்கு',
];

/// Words that only point at the ordinal: "first one", "அந்த first மாடு".
const _choiceFillers = {
  'one',
  'ஒன்',
  'ஒன்னு',
  'ஒண்ணு',
  'onnu',
  'the',
  'that',
  'அந்த',
  'antha',
  'andha',
  'மாடு',
  'maadu',
  'madu',
  'cow',
  'தான்',
  'than',
  'thaan',
  'dhaan',
  'st',
  'nd',
  'rd',
  'th',
};

/// 0 for "first", 1 for "second", 2 for "third", -1 for "last"; null when
/// the word is no ordinal.
int? _ordinalOf(String token) {
  final key = phoneticKey(token);
  if (key.isEmpty) return null;
  // first, firstu, farst, ஃபர்ஸ்ட், ஃபஸ்ட், முதல், முதலாவது, மொதல்ல,
  // முதலாம், மொத, ஒன்னாவது, ஒன்றாவது.
  if (key.startsWith('pirst') ||
      key.startsWith('parst') ||
      key == 'past' ||
      key == 'pust' ||
      key.startsWith('mutal') ||
      key.startsWith('motal') ||
      key == 'muta' ||
      key == 'mota' ||
      key.startsWith('onavatu') ||
      key.startsWith('onravatu') ||
      key == 'onam' ||
      key == 'onram') {
    return 0;
  }
  // second, செகண்ட், ரெண்டாவது, இரண்டாவது, ரெண்டாம்.
  if (key.startsWith('sekont') ||
      key.startsWith('sekant') ||
      key.startsWith('rentavatu') ||
      key.startsWith('irantavatu') ||
      key == 'rentam' ||
      key == 'irantam') {
    return 1;
  }
  // third, தேர்ட், மூணாவது, மூன்றாவது, மூணாம்.
  if (key == 'tirt' ||
      key == 'tert' ||
      key == 'tart' ||
      key.startsWith('munavatu') ||
      key.startsWith('munravatu') ||
      key == 'munam' ||
      key == 'munram') {
    return 2;
  }
  // last, லாஸ்ட், கடைசி, கடைசியா.
  if (key == 'last' || key == 'lastu' || key.startsWith('katais')) return -1;
  return null;
}

/// The offered cow [text] picks when VIMO asked which of [choices] was
/// meant, or null when the words pick none (VIMO asks again).
///
/// The name said exactly as registered wins over a sound-alike twin
/// ("செவ்வாள" when the ranch also has "Chevala": both sound the same, so
/// only the written name can tell them apart). Then an ordinal ("first one",
/// "முதலாவது", "ரெண்டாவது", "last"), then a bare number with no milk unit
/// ("1", "ரெண்டு"), counted in the order VIMO offered them.
OfferedCowPick? pickOfferedCow(
  String text,
  List<String> choices, {
  Map<String, List<String>> aliases = const {},
}) {
  if (choices.length < 2) return null;
  final tokens = voiceTokens(text);
  if (tokens.isEmpty) return null;

  OfferedCowPick picked(int index, String how, List<String> words) {
    final cow = choices[index];
    final only = {if (aliases[cow] != null) cow: aliases[cow]!};
    final read = parseVoiceCommand(words.join(' '), [cow], aliases: only);
    return OfferedCowPick(
      cow,
      index,
      how,
      VoiceCommand(
        text: text.trim(),
        tokens: read.tokens,
        wake: read.wake,
        rest: read.rest,
        cows: [CowGuess(cow, 1, read.cow?.tokens ?? const {})],
        litres: read.litres,
        quantityOptions: read.quantityOptions,
        invalidQuantity: read.invalidQuantity,
        yes: read.yes,
        no: read.no,
        cancel: read.cancel,
        finish: read.finish,
        correction: read.correction,
        session: read.session,
        yesterday: read.yesterday,
      ),
    );
  }

  // 1. A name said exactly as registered (or echoed: "செவ்வாளா").
  bool saidAsWritten(String spelling) {
    final nameTokens = voiceTokens(spelling);
    if (nameTokens.isEmpty) return false;
    if (_indexOfSequence(tokens, nameTokens) >= 0) return true;
    if (nameTokens.length != 1) return false;
    final name = nameTokens.single;
    if (!RegExp(r'[஀-௿]$').hasMatch(name)) return false;
    final stems = {
      name,
      if (name.endsWith('்')) name.substring(0, name.length - 1),
    };
    return tokens.any(
      (t) => stems.any(
        (stem) => _echoEndings.any((ending) => t == '$stem$ending'),
      ),
    );
  }

  final exact = <int>[
    for (int i = 0; i < choices.length; i++)
      if ({
        choices[i],
        ...?aliases[choices[i]],
      }.any((s) => s.trim().isNotEmpty && saidAsWritten(s.trim())))
        i,
  ];
  if (exact.length == 1) return picked(exact.single, 'name', tokens);
  if (exact.length > 1) return null;

  // 2. An ordinal: "first one", "அந்த ரெண்டாவது மாடு", "2nd", "கடைசி".
  int? place;
  final words = <String>[];
  for (int i = 0; i < tokens.length; i++) {
    final t = tokens[i];
    var ordinal = _ordinalOf(t);
    // "2nd", "1st": a number with an ordinal ending.
    if (ordinal == null &&
        i + 1 < tokens.length &&
        const {'st', 'nd', 'rd', 'th'}.contains(tokens[i + 1])) {
      final n = double.tryParse(t);
      if (n != null && n == n.roundToDouble() && n >= 1) {
        ordinal = n.toInt() - 1;
      }
    }
    if (ordinal == null) {
      words.add(t);
      continue;
    }
    final at = ordinal < 0 ? choices.length - 1 : ordinal;
    if (at >= choices.length || (place != null && place != at)) return null;
    place = at;
    // The ordinal stands in for the name: "first one 5 litre" → "<name> 5 litre".
    while (words.isNotEmpty && _choiceFillers.contains(words.last)) {
      words.removeLast();
    }
    words.add('\u0000');
    while (i + 1 < tokens.length && _choiceFillers.contains(tokens[i + 1])) {
      i++;
    }
  }
  if (place != null) {
    final name = choices[place];
    return picked(place, 'ordinal', [
      for (final w in words) ...(w == '\u0000' ? voiceTokens(name) : [w]),
    ]);
  }

  // 3. A bare number when no quantity is meant: "1", "ரெண்டு", "two".
  if (tokens.any(_isUnit)) return null;
  final numbers = [
    for (int i = 0; i < tokens.length; i++)
      if (_numberValue(tokens[i]) != null) i,
  ];
  if (numbers.length != 1) return null;
  final n = _numberValue(tokens[numbers.single])!;
  if (n != n.roundToDouble() || n < 1 || n > choices.length) return null;
  final rest = [
    for (int i = 0; i < tokens.length; i++)
      if (i != numbers.single && !_choiceFillers.contains(tokens[i])) tokens[i],
  ];
  // Only the number (and pointing words): anything more is not a pick.
  if (rest.any((t) => !_yesWords.contains(t) && !_wakeLike(t))) return null;
  return picked(n.toInt() - 1, 'number', [
    ...rest,
    ...voiceTokens(choices[n.toInt() - 1]),
  ]);
}

bool _wakeLike(String token) => findWakeWord([token]) == 0;
