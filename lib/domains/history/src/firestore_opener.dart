/// Opens Firestore on first use, so the history adapter's construction stays
/// free of a Firebase app (ADR 0013, #766).
///
/// The history recorder hangs off the platform DomainEventBus, which the
/// composition root builds eagerly from every registered subscriber
/// (`GetIt.findAll`). Resolving Firestore in a constructor would make that
/// construction — and with it every test that resolves the graph — require an
/// initialized Firebase app. The opener defers the handle to the first event
/// or query; a failure there is caught by the bus's fail-soft publish.
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';

/// Opens the default Firestore instance on first call.
@lazySingleton
class FirestoreOpener {
  FirebaseFirestore? _opened;

  /// Opens the default Firestore instance, or returns the one already open.
  FirebaseFirestore call() => _opened ??= FirebaseFirestore.instance;
}

/// The test twin of [FirestoreOpener]: pinned to one handle, so adapters
/// under test never open the real Firestore. Not registered with injectable;
/// tests construct it directly.
class FixedFirestoreOpener extends FirestoreOpener {
  FixedFirestoreOpener(this.firestore);

  final FirebaseFirestore firestore;

  @override
  FirebaseFirestore call() => firestore;
}
