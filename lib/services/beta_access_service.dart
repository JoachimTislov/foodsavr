import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../interfaces/i_auth_service.dart';

/// The server-side early-access step of module resolution (#863 follow-up):
/// admins (a `roles/admins` entry) and members of a feature group
/// (`beta/{group}/members/{uid}`, granted by consuming a single-use invite).
/// Never Remote Config: the flag is bypassable by design, membership is
/// enforced in the security rules, so a modified client that ignores the
/// flag gains nothing the rules do not already permit.
@lazySingleton
class BetaAccessService extends ChangeNotifier {
  BetaAccessService(this._auth, this._firestore, this._logger) {
    _subscription = _auth.authStateChanges.listen((_) => reload());
  }

  final IAuthService _auth;
  final FirebaseFirestore _firestore;
  final Logger _logger;
  StreamSubscription<User?>? _subscription;
  Future<void>? _reload;

  bool _isAdmin = false;
  final Set<String> _groups = {};

  /// Groups to probe on [reload]; others are probed on demand via [hasAccess]
  /// and cached. Today only the catalog module declares a beta group.
  static const _probedGroups = ['catalog_beta'];

  /// Whether the signed-in user is listed in `roles/admins`. The rules let
  /// only admins read that document, so a permission-denied read means not
  /// an admin — the same probe [CatalogApi.canReviewGlobalCandidates] uses.
  bool get isAdmin => _isAdmin;

  /// Whether the user has the [groupId] early-access group (or is an admin,
  /// which implies every group). Unknown groups start false; call [reload]
  /// (or this getter after a [reload]) once membership may have changed.
  bool hasAccess(String groupId) {
    if (_isAdmin) return true;
    if (!_probedGroups.contains(groupId) && !_probed.containsKey(groupId)) {
      unawaited(_probeGroup(groupId));
    }
    return _groups.contains(groupId);
  }

  final Map<String, Future<void>> _probed = {};

  Future<void> _probeGroup(String groupId) {
    return _probed[groupId] ??= _probe(
      groupId,
    ).whenComplete(() => _probed.remove(groupId));
  }

  Future<void> _probe(String groupId) async {
    final uid = _auth.getUserId();
    if (uid == null || uid.isEmpty) return;
    try {
      final grant = await _firestore.doc('beta/$groupId/members/$uid').get();
      if (grant.exists && !_groups.contains(groupId)) {
        _groups.add(groupId);
        notifyListeners();
      }
    } on FirebaseException catch (e) {
      _logger.w('Beta group $groupId probe failed: $e');
    }
  }

  /// Reloads membership after sign-in/out and after redeeming an invite.
  Future<void> reload() {
    return _reload ??= _load().whenComplete(() => _reload = null);
  }

  Future<void> _load() async {
    final uid = _auth.getUserId();
    if (uid == null || uid.isEmpty) {
      // Signing out: clear silently. The resolver refreshes anyway through
      // the auth controller's own notification, and an extra refresh here
      // would re-evaluate a stale route mid-sign-out and override the
      // signed-out landing redirect with /auth.
      _isAdmin = false;
      _groups.clear();
      return;
    }
    // A non-admin is rejected on the read itself, not by the document.
    try {
      final admins = await _firestore.doc('roles/admins').get();
      _isAdmin = admins.data()?[uid] == true;
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') {
        _logger.w('Admin probe failed; treating as non-admin: $e');
      }
      _isAdmin = false;
    }
    await _probe('catalog_beta');
    notifyListeners();
  }

  /// Consumes a single-use invite transactionally and grants the caller the
  /// invite's feature group. One invite equals exactly one user: the
  /// transaction moves `usedBy` from null to the caller's uid, and the
  /// member row may only be created for the invite that was consumed (the
  /// rules re-check both facts server-side). Then forces a token refresh so
  /// any claim added by the follow-up Cloud Function applies immediately.
  Future<void> redeemInvite(String inviteId) async {
    final uid = _auth.getUserId();
    if (uid == null || uid.isEmpty) {
      throw StateError('redeemInvite requires a signed-in user');
    }
    final invite = _firestore.doc('betaInvites/$inviteId');
    final groupId = await _firestore.runTransaction<String?>((tx) async {
      final snapshot = await tx.get(invite);
      final data = snapshot.data();
      if (data == null) throw StateError('invite not found');
      if (data['usedBy'] != null) {
        throw StateError('invite already used');
      }
      final feature = data['feature'] as String?;
      if (feature == null || feature.isEmpty) {
        throw StateError('invite has no feature group');
      }
      tx.update(invite, {'usedBy': uid});
      tx.set(_firestore.doc('beta/$feature/members/$uid'), {
        'inviteId': inviteId,
      });
      return feature;
    });
    if (groupId != null) {
      await _auth.currentUser?.getIdToken(true);
      await reload();
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}
