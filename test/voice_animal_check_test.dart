import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_management/voice_animal_check.dart';

void main() {
  const milkCows = ['Lakshmi', 'Kaveri', 'Gowri'];
  const animals = [
    RanchAnimalName('Lakshmi', type: 'cow'),
    RanchAnimalName('Kaveri', type: 'cow'),
    RanchAnimalName('Gowri', type: 'cow'),
    RanchAnimalName('Rani', type: 'calf'),
    RanchAnimalName('Raja', type: 'cow', male: true),
    RanchAnimalName('Ponni', type: 'cow', status: 'Sold'),
  ];

  SpokenAnimal? check(String text, {String? cowWords}) => checkSpokenAnimal(
    text: text,
    cowWords: cowWords,
    milkCows: milkCows,
    animals: animals,
  );

  test('a calf: no milk for it', () {
    final a = check('ராணி அஞ்சு லிட்டர்', cowWords: 'ராணி');
    expect(a?.kind, SpokenAnimalKind.calf);
    expect(a?.name, 'Rani');
  });

  test('a bull: no milk for it', () {
    final a = check('ராஜா மூணு லிட்டர்', cowWords: 'ராஜா');
    expect(a?.kind, SpokenAnimalKind.bull);
    expect(a?.name, 'Raja');
  });

  test('a sold cow: no longer on the ranch', () {
    final a = check('பொன்னி நாலு லிட்டர்', cowWords: 'பொன்னி');
    expect(a?.kind, SpokenAnimalKind.gone);
    expect(a?.status, 'Sold');
  });

  test('close to a milking cow: ask "is it this cow?"', () {
    final a = check('லச்சுமி அஞ்சு லிட்டர்', cowWords: 'லச்சுமி');
    expect(a?.kind, SpokenAnimalKind.similarCow);
    expect(a?.name, 'Lakshmi');
    expect(a?.choices, contains('Lakshmi'));
  });

  test('a clearly different name: not in the list', () {
    final a = check('கண்மணி அஞ்சு லிட்டர்', cowWords: 'கண்மணி');
    expect(a?.kind, SpokenAnimalKind.unknown);
    expect(a?.heard, 'கண்மணி');
  });

  test('no name at all: nothing to say, just ask which cow', () {
    expect(check('அஞ்சு லிட்டர்'), isNull);
    expect(check('டிவி போடு'), isNull);
    expect(check(''), isNull);
  });

  test('numbers are never taken as a name', () {
    expect(check('5 லிட்டர்', cowWords: '5 லிட்டர்')?.kind, isNot(SpokenAnimalKind.unknown));
  });

  test('with no other animals, only milking cows are compared', () {
    final a = checkSpokenAnimal(
      text: 'கவேரி',
      cowWords: 'கவேரி',
      milkCows: milkCows,
      animals: const [],
    );
    expect(a?.kind, SpokenAnimalKind.similarCow);
    expect(a?.name, 'Kaveri');
  });
}
