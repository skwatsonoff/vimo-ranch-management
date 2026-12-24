# VIMO review frames

Flutter test output from the [branch capture](https://github.com/skwatsonoff/vimo-ranch-management/actions/runs/50753643617). These files are test references only. They are never used to animate the companion. The standing art still awaits owner approval.

Each sheet uses an independent simulation per square, sampled after 18 steps at 60 Hz with a synthetic mic level of 0.54. Read from left to right.

| First | Second | Third | Fourth |
|---|---|---|---|
| Greeting | Listening | Hearing | Thinking |
| Speaking with no audio, mouth at rest | Draft added | Report saved | Soft idle |
| Error | Asking | Warning | Confused |

[High](pair_high.png) · [Mid](pair_mid.png) · [Low](pair_low.png)

Run `flutter test test/mascot/golden_test.dart` from the repository root. The comparison decodes each PNG and checks the full surface for differences. Review any changes in font rasterisation, eye closure, joints and face placement before updating these images. The tests never rewrite them.
