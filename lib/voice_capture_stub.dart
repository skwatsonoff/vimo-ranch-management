import 'voice_capture.dart';

/// Away from the browser there is no web capture.
CaptureBackend? webCaptureBackend() => null;

/// Legacy downloaded speech models in this browser (none away from it).
Future<List<String>> legacyEarCaches() async => const [];
Future<int> removeLegacyEarCaches() async => 0;

void primeWebVoice(bool speaker, bool preview) {}
void cancelWebVoice() {}
void closePreview() {}
Future<String> webReply(String text, String language, String voice,
    List<int> bytes, void Function(int) started, bool preview) async => 'failed';

void configureCapture(bool live) {}
bool captureSoftSleep(bool enable) => false;

bool micOwnsAudio()=>false;
void webFeedback(int pattern){}
void playCaptureCue(List<int> bytes,double volume){}

void frameProbe(String state, bool reset){}
String finishFrameProbe()=>'{}';
