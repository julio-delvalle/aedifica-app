import 'dart:async';

import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/detector_prediction.dart';
import 'package:camera_test_app/ui/scan/scan_review_controller.dart';
import 'package:flutter/widgets.dart' show ImageProvider;

/// The auth session and photo a quick-scan analysis started with.
class ScanCaptureTicket {
  const ScanCaptureTicket._(
    this.userId,
    this.sessionGeneration,
    this.photoGeneration,
  );

  /// Who was signed in when the analysis started (null: nobody).
  final String? userId;
  final int sessionGeneration;
  final int photoGeneration;
}

/// Ties a quick-scan result to the session it was obtained in, so it can only
/// be saved by that same session.
///
/// The session generation advances on every change of signed-in user, so
/// A → sign-out → A also invalidates A's earlier results: comparing the user
/// id alone would not. Auth events that keep the same user (e.g. a token
/// refresh) don't invalidate anything.
class ScanSessionGuard {
  ScanSessionGuard({required AuthUserSource authUserSource})
      : _authUserSource = authUserSource;

  final AuthUserSource _authUserSource;
  StreamSubscription<String?>? _subscription;
  String? _userId;
  int _sessionGeneration = 0;

  void start() {
    _userId = _authUserSource.currentUserId;
    _subscription ??= _authUserSource.userIdChanges.listen((userId) {
      if (userId == _userId) return;
      _userId = userId;
      _sessionGeneration++;
    });
  }

  /// Stamps an analysis of photo [photoGeneration] before any async work.
  ScanCaptureTicket begin({required int photoGeneration}) {
    return ScanCaptureTicket._(_userId, _sessionGeneration, photoGeneration);
  }

  /// True while [ticket]'s session and photo are both still the current ones
  /// and someone was signed in when it was issued.
  bool canSave(ScanCaptureTicket ticket, {required int photoGeneration}) {
    final owner = ticket.userId;
    return owner != null &&
        ticket.sessionGeneration == _sessionGeneration &&
        ticket.photoGeneration == photoGeneration &&
        owner == _userId &&
        owner == _authUserSource.currentUserId;
  }

  /// A new draft owned by [ticket]'s user, or null if the ticket is no longer
  /// valid. The owner is never reassigned to whoever is signed in now.
  ScanDraft? draftFor(
    ScanCaptureTicket ticket, {
    required int photoGeneration,
    required DetectorResult result,
    required String source,
    ImageProvider? image,
  }) {
    if (!canSave(ticket, photoGeneration: photoGeneration)) return null;
    return ScanDraft(
      ownerUserId: ticket.userId!,
      source: source,
      result: result,
      image: image,
    );
  }

  void dispose() {
    _subscription?.cancel();
    _subscription = null;
  }
}
