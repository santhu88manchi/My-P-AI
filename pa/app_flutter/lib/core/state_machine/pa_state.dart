enum PaState {
  idle,
  hotwordArmed,
  listening,
  transcribing,
  thinking,
  speaking,
  interrupted,
  unknown,
}

PaState paStateFromNative(int value) {
  switch (value) {
    case 0:
      return PaState.idle;
    case 1:
      return PaState.hotwordArmed;
    case 2:
      return PaState.listening;
    case 3:
      return PaState.transcribing;
    case 4:
      return PaState.thinking;
    case 5:
      return PaState.speaking;
    case 6:
      return PaState.interrupted;
    default:
      return PaState.unknown;
  }
}
