import '../voice_session.dart';

int priority(VoiceState s)=>switch(s){
  VoiceState.error || VoiceState.quotaExhausted || VoiceState.interrupted ||
  VoiceState.saveFailed || VoiceState.permissionWaiting || VoiceState.closed ||
  VoiceState.offline => 0,
  VoiceState.speaking || VoiceState.asking || VoiceState.confirming => 1,
  VoiceState.processing || VoiceState.hearing || VoiceState.transcribing ||
  VoiceState.listening || VoiceState.thinking || VoiceState.micConnecting => 2,
  VoiceState.drafted || VoiceState.saved || VoiceState.understood => 3,
  _=>4
};

class MascotDirector {
  VoiceState state=VoiceState.entering;
  double age=0;
  VoiceState? gesture;
  double sinceGesture=0;
  void update(VoiceState next){
    if(next==state)return;
    if(priority(next)<=2) gesture=null;
    if(next==VoiceState.listening && state==VoiceState.softIdle)gesture=VoiceState.waking;
    state=next;age=0;
  }
  void onEvent(VoiceEventKind event){
    if(priority(state)<=1)return;
    gesture=switch(event){
      VoiceEventKind.entryDrafted=>VoiceState.drafted,
      VoiceEventKind.entryCorrected || VoiceEventKind.entryUndone=>VoiceState.understood,
      VoiceEventKind.duplicateWarned || VoiceEventKind.saleRejected=>VoiceState.warning,
      VoiceEventKind.offTopic=>VoiceState.confused,
      VoiceEventKind.reportSaved=>VoiceState.saved,
      VoiceEventKind.networkRestored=>VoiceState.reconnecting,
      _=>null,
    };
    sinceGesture=0;
  }
  void step(double dt){
    age+=dt;sinceGesture+=dt;
    if(sinceGesture>(gesture==VoiceState.saved?2.8:1.1))gesture=null;
  }
  VoiceState get pose {
    if(gesture!=null && priority(state)>1)return gesture!;
    if(state==VoiceState.idle||state==VoiceState.needsTap){
      if(age<.42)return VoiceState.entering;
      if(age<2)return VoiceState.greeting;
      if(age>20&&age%21<2.5)return VoiceState.looking;
    }
    return state;
  }
}
