/// Who may set a ringtone from which track.
///
/// ## The rule
/// Ringtone actions are a **signed-in** feature, and the track's own tier is
/// respected on top of that:
///
/// | Listener            | Free track                   | Paid track                   |
/// |---------------------|------------------------------|------------------------------|
/// | Signed out          | no (must sign in first)      | no (must sign in first)      |
/// | Signed in, free     | yes - unlimited              | no - paid plan required      |
/// | Signed in, paid     | yes - unlimited              | yes - unlimited              |
///
/// "Unlimited" is literal: there is no counter, no daily cap and no
/// once-per-track restriction anywhere in this file, in
/// `RingtoneService`/`RingtoneBridge`, or in the screens that call them. Both
/// actions - setting the track's available ringtone and setting a custom
/// 25-30 second clip - are subject to exactly the same rule.
///
/// ## Where the rule is enforced
///  * [canUse] gates the UI before anything is downloaded or set.
///  * The same check runs again in `RingtoneService` (defence in depth: a
///    widget is not an authority).
///  * The playback gates in `PremiumAccess` already keep a free listener from
///    playing a paid track at all, so a locked track normally never becomes the
///    active one this action reads.
library;

import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/modules/monetization/premium_access.dart';

/// Pure decision for one listener and one track tier.
///
/// Kept free of Riverpod so the whole matrix above can be unit tested without a
/// container (see `test/modules/monetization/ringtone_access_test.dart`).
bool canUseTrackForRingtone({
  required bool signedIn,
  required bool premium,
  required bool paidTrack,
}) =>
    signedIn && (!paidTrack || premium);

/// [canUseTrackForRingtone] for a track and the app's live session state.
///
/// [ref] may be a `WidgetRef` or a `Ref`, matching [PremiumAccess.isPremiumUser].
/// A null track (nothing playing) can never be used.
bool canUseTrackForRingtoneNow(SangeetTrackObject? track, dynamic ref) {
  if (track == null) return false;
  return canUseTrackForRingtone(
    signedIn: PremiumAccess.isSignedIn(ref),
    premium: PremiumAccess.isPremiumUser(ref),
    paidTrack: PremiumAccess.isPaidTrack(track),
  );
}

/// Why a listener may not use a track's ringtone, for a screen that wants to
/// say so precisely. Returns null when the track IS usable.
enum RingtoneAccessDenial {
  /// Nothing is playing.
  nothingPlaying,

  /// Every ringtone action needs an account.
  signInRequired,

  /// The track is a paid track and the listener has no paid plan.
  paidPlanRequired,
}

RingtoneAccessDenial? ringtoneAccessDenial(
  SangeetTrackObject? track,
  dynamic ref,
) {
  if (track == null) return RingtoneAccessDenial.nothingPlaying;
  if (!PremiumAccess.isSignedIn(ref)) return RingtoneAccessDenial.signInRequired;
  if (PremiumAccess.isPaidTrack(track) && !PremiumAccess.isPremiumUser(ref)) {
    return RingtoneAccessDenial.paidPlanRequired;
  }
  return null;
}
