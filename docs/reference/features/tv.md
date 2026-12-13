# Android TV

NaviVibe includes a dedicated 10-foot interface designed for TV screens and directional-pad (D-pad) remotes rather than a stretched phone UI.

---

## What it does

- **Leanback launcher integration:** Registers `android.intent.category.LEANBACK_LAUNCHER` and `tv_banner.png` (`android/app/src/main/AndroidManifest.xml`). Runtime platform detection queries `com.navivibe/android` (`isTelevision`, `isLowRam`) in `lib/utils/platform_utils.dart`.
- **10-foot shell (`TvShell` & `TvFrame`):** Wraps the entire app in `TvFrame`, scaling UI cleanly to a `1280` logical-pixel canvas with safe overscan margins, replacing the phone bottom dock with a left `200 px` `TvRail`, tab navigators, and bottom `TvPlayerBar`.
- **D-pad focus & shortcuts (`NaviFocusable`, `NaviFocusRing`, `NaviPressable`):** Forces `FocusHighlightStrategy.alwaysTraditional` for crisp focus rings everywhere:
  - Long-press **Select** (`500 ms`) or press the remote **Menu** key on song rows to open `OptionsMenu`.
  - Press **Select** on the Equalizer curve (`EqCurve`) to enter or exit per-band arrow-key editing.
  - Press remote **Voice / Search** keys (`speechInputToggle` / `browserSearch`) to jump to **Search** and launch speech dictation (`SpeechToTextEngine`, `20 s` max).
  - **System Back** closes dialogs/sheets first, pops active tab stacks, focuses `TvRail`, and exits only on the Home root.
- **TV QR pairing (`TvPairScreen`):** Signs TV in effortlessly from another signed-in phone or PC using QR + 6-character encrypted pairing (details in [Getting started](../getting-started.md#android-tv-pairing-tvpairscreen)).
- **Constrained-device defaults:** Automatically sets `motion_level` to `'reduced'` and caps Flutter's in-memory image cache at `12 MB` / `30` items when `isTelevision` or `isLowRam` is true.
- **Preview Feed auto-advance:** In **Discover New Music** (`PreviewFeedScreen`), making a Keep/Skip decision auto-advances smoothly after `900 ms` on TV.

---

## Limits

- Wrapped video (`MediaCodec` MP4) and social app deep sharing targets target Android phones (`!isTv`), though interactive Wrapped stories remain viewable on TV.
- EQ curve editing requires toggling band-edit mode with **Select** before Up/Down adjusts dB.

---

## Files

- `lib/widgets/shell/{tv_shell.dart,tv_frame.dart}`, `lib/core/focus/navi_focus.dart`, `lib/features/pairing/ui/tv_pair_screen.dart`, `lib/features/equalizer/ui/eq_curve.dart`, `lib/utils/platform_utils.dart`, `lib/main.dart`, `android/app/src/main/AndroidManifest.xml`, `android/app/src/main/kotlin/com/navivibe/navivibe/MainActivity.kt`
