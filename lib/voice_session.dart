enum VoiceState {
  closed, entering,greeting,idle,looking,attention,preparing,needsTap,permissionWaiting,
  micConnecting,listening,hearing,transcribing,processing,thinking,understood,
  asking,speaking,waiting,confirming,drafted,saved,warning,error,confused,offline,
  reconnecting,softIdle,waking,paused,interrupted,leaving,quotaExhausted,report,saving,saveFailed
}

enum VoiceEventKind {
  entryDrafted,entryCorrected,entryUndone,duplicateWarned,saleRejected,offTopic,
  reportOpened,reportSaved,reportSaveFailed,networkLost,networkRestored,
  ttsStarted,ttsEnded,ttsFailed,bargeIn,screenHidden,screenShown
}

sealed class VoiceSessionState {
  const VoiceSessionState();
  VoiceState get state;
}

class VoiceSession extends VoiceSessionState {
  @override
  final VoiceState state;
  const VoiceSession(this.state);
  factory VoiceSession.project({bool hidden=false,bool interrupted=false,
      bool permission=false,bool error=false,bool quota=false,bool offline=false,
      bool saved=false,bool saving=false,bool report=false,bool playing=false,
      bool connecting=false,bool needsTap=false,bool softIdle=false,
      bool hearing=false,bool receiving=false,bool thinking=false,bool processing=false,
      bool asking=false,bool confirming=false,bool ready=false,bool running=false}){
    if(hidden)return const VoiceSession(VoiceState.closed);
    if(interrupted)return const VoiceSession(VoiceState.interrupted);
    if(permission)return const VoiceSession(VoiceState.permissionWaiting);
    if(quota)return const VoiceSession(VoiceState.quotaExhausted);
    if(offline)return const VoiceSession(VoiceState.offline);
    if(error)return const VoiceSession(VoiceState.error);
    if(saved)return const VoiceSession(VoiceState.saved);
    if(saving)return const VoiceSession(VoiceState.saving);
    if(report)return const VoiceSession(VoiceState.report);
    if(playing)return const VoiceSession(VoiceState.speaking);
    if(connecting)return const VoiceSession(VoiceState.micConnecting);
    if(needsTap)return const VoiceSession(VoiceState.needsTap);
    if(softIdle)return const VoiceSession(VoiceState.softIdle);
    if(thinking)return const VoiceSession(VoiceState.thinking);
    if(processing)return const VoiceSession(VoiceState.processing);
    if(receiving)return const VoiceSession(VoiceState.transcribing);
    if(hearing)return const VoiceSession(VoiceState.hearing);
    if(confirming)return const VoiceSession(VoiceState.confirming);
    if(asking)return const VoiceSession(VoiceState.asking);
    if(ready)return const VoiceSession(VoiceState.listening);
    return VoiceSession(running?VoiceState.preparing:VoiceState.idle);
  }
}
