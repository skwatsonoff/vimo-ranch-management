import '../voice_session.dart';
import 'lip_sync.dart';

/// What VIMO shows for as long as something goes on.
enum CompanionPose {
  /// Hands clasped, looking on: waiting, or something needs the owner first.
  calm,

  /// Hand to the ear: the owner is speaking.
  hear,

  /// Calm, with the thinking dots: the sentence is being understood.
  think,

  /// The mouth follows the voice that is really heard.
  talk,

  /// Leaning in: VIMO asked something and waits for the answer.
  ask,

  /// Eyes closed: resting until somebody speaks.
  rest,
}

/// A short move for one thing that happened. Never more than one at a time,
/// never the whole dance.
enum CompanionPlay { wave, joy, hug }

/// One activity, one pose.
CompanionPose companionPose(VoiceState state) => switch (state) {
  VoiceState.hearing ||
  VoiceState.transcribing ||
  VoiceState.attention => CompanionPose.hear,
  VoiceState.processing || VoiceState.thinking => CompanionPose.think,
  VoiceState.speaking || VoiceState.greeting => CompanionPose.talk,
  VoiceState.asking ||
  VoiceState.confirming ||
  VoiceState.confused => CompanionPose.ask,
  VoiceState.softIdle || VoiceState.closed || VoiceState.leaving => CompanionPose.rest,
  _ => CompanionPose.calm,
};

/// Joy is only for good news. An undo, a correction, a refusal or a fault is
/// never celebrated.
CompanionPlay? companionPlay(VoiceEventKind event) => switch (event) {
  VoiceEventKind.entryDrafted => CompanionPlay.joy,
  VoiceEventKind.reportSaved => CompanionPlay.hug,
  _ => null,
};

/// VIMO did not get what it needed: it leans in while it waits.
bool companionCurious(VoiceEventKind event) =>
    event == VoiceEventKind.offTopic ||
    event == VoiceEventKind.saleRejected ||
    event == VoiceEventKind.duplicateWarned;

/// The states in which a short move gives way at once: the owner is speaking,
/// or something went wrong.
bool companionYields(VoiceState state) =>
    companionPose(state) == CompanionPose.hear ||
    state == VoiceState.error ||
    state == VoiceState.offline ||
    state == VoiceState.quotaExhausted ||
    state == VoiceState.interrupted ||
    state == VoiceState.closed;

/// The mouth shape for the sound that is heard now; null is the closed smile.
String? companionMouth(Viseme sound, double jaw) {
  if (jaw < .12) return null;
  return switch (sound) {
    Viseme.rest || Viseme.mbp => null,
    Viseme.u || Viseme.o => 'round',
    Viseme.aa => 'open',
    Viseme.ai || Viseme.kg => jaw > .5 ? 'open' : 'wide',
    Viseme.ei || Viseme.tl || Viseme.sy || Viseme.vf => 'wide',
  };
}
