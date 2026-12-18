import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

typedef FirestoreRuleCheck =
    void Function(String op, String path, Map<String, dynamic>? data);

/// Thin [FirebaseFirestore] test wrapper around [FakeFirebaseFirestore] that
/// enforces a rule predicate before reads, writes, and transaction commits.
class RuleGatedFirestore extends Fake implements FirebaseFirestore {
  RuleGatedFirestore(this._inner, this._check);

  final FakeFirebaseFirestore _inner;
  final FirestoreRuleCheck _check;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) =>
      RuleGatedCollection(_inner.collection(collectionPath), _check);

  @override
  DocumentReference<Map<String, dynamic>> doc(String documentPath) =>
      RuleGatedDocument(_inner.doc(documentPath), _check);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) => _inner.runTransaction<T>(
    (innerTx) async {
      final tx = _RuleGatedTransaction(innerTx, _check);
      final result = await transactionHandler(tx);
      tx.applyValidatedWrites();
      return result;
    },
    timeout: timeout,
    maxAttempts: maxAttempts,
  );

  @override
  WriteBatch batch() => _RuleGatedWriteBatch(_inner.batch(), _check);
}

class _RuleGatedWriteBatch extends Fake implements WriteBatch {
  _RuleGatedWriteBatch(this._inner, this._check);

  final WriteBatch _inner;
  final FirestoreRuleCheck _check;
  final List<void Function()> _stagedChecks = [];
  final List<void Function()> _stagedWrites = [];

  DocumentReference<T> _unwrap<T>(DocumentReference<T> ref) {
    if (ref case final RuleGatedDocument gated) {
      return gated._inner as DocumentReference<T>;
    }
    return ref;
  }

  @override
  void set<T>(
    DocumentReference<T> documentReference,
    T data, [
    SetOptions? options,
  ]) {
    final payload = data is Map ? Map<String, dynamic>.from(data) : null;
    _stagedChecks.add(() => _check('set', documentReference.path, payload));
    final unwrapped = _unwrap(documentReference);
    _stagedWrites.add(() => _inner.set(unwrapped, data, options));
  }

  @override
  void update<T>(DocumentReference<T> documentReference, T data) {
    final payload = data is Map
        ? <String, dynamic>{
            for (final entry in data.entries) entry.key.toString(): entry.value,
          }
        : null;
    _stagedChecks.add(() => _check('update', documentReference.path, payload));
    final unwrapped = _unwrap(documentReference);
    _stagedWrites.add(() => _inner.update(unwrapped, data));
  }

  @override
  void delete(DocumentReference documentReference) {
    _stagedChecks.add(() => _check('delete', documentReference.path, null));
    final unwrapped = _unwrap(documentReference);
    _stagedWrites.add(() => _inner.delete(unwrapped));
  }

  @override
  Future<void> commit() async {
    for (final check in _stagedChecks) {
      check();
    }
    for (final write in _stagedWrites) {
      write();
    }
    await _inner.commit();
  }
}

class _RuleGatedTransaction extends Fake implements Transaction {
  _RuleGatedTransaction(this._inner, this._check);

  final Transaction _inner;
  final FirestoreRuleCheck _check;
  final List<void Function()> _stagedWrites = [];
  final List<void Function()> _stagedChecks = [];

  DocumentReference<T> _unwrap<T>(DocumentReference<T> ref) {
    if (ref case final RuleGatedDocument gated) {
      return gated._inner as DocumentReference<T>;
    }
    return ref;
  }

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) {
    _check('get', documentReference.path, null);
    return _inner.get(_unwrap(documentReference));
  }

  @override
  Transaction set<T>(
    DocumentReference<T> documentReference,
    T data, [
    SetOptions? options,
  ]) {
    final payload = data is Map ? Map<String, dynamic>.from(data) : null;
    _stagedChecks.add(() => _check('set', documentReference.path, payload));
    final unwrapped = _unwrap(documentReference);
    _stagedWrites.add(() => _inner.set(unwrapped, data, options));
    return this;
  }

  @override
  Transaction update(
    DocumentReference<Object?> documentReference,
    Map<Object, Object?> data,
  ) {
    final payload = <String, dynamic>{
      for (final entry in data.entries) entry.key.toString(): entry.value,
    };
    _stagedChecks.add(() => _check('update', documentReference.path, payload));
    final unwrapped = _unwrap(documentReference);
    _stagedWrites.add(() => _inner.update(unwrapped, data));
    return this;
  }

  @override
  Transaction delete(DocumentReference<Object?> documentReference) {
    _stagedChecks.add(() => _check('delete', documentReference.path, null));
    final unwrapped = _unwrap(documentReference);
    _stagedWrites.add(() => _inner.delete(unwrapped));
    return this;
  }

  void applyValidatedWrites() {
    for (final check in _stagedChecks) {
      check();
    }
    for (final write in _stagedWrites) {
      write();
    }
  }
}

// ignore: subtype_of_sealed_class
class RuleGatedCollection extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  RuleGatedCollection(this._inner, this._check);

  final CollectionReference<Map<String, dynamic>> _inner;
  final FirestoreRuleCheck _check;

  @override
  String get path => _inner.path;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) =>
      RuleGatedDocument(_inner.doc(path), _check);

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    _check('list', _inner.path, null);
    return _inner.get(options);
  }

  @override
  Query<Map<String, dynamic>> orderBy(
    Object field, {
    bool descending = false,
  }) => RuleGatedQuery(
    _inner.orderBy(field, descending: descending),
    _inner.path,
    _check,
  );

  @override
  Query<Map<String, dynamic>> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) => RuleGatedQuery(
    _inner.where(
      field,
      isEqualTo: isEqualTo,
      isNotEqualTo: isNotEqualTo,
      isLessThan: isLessThan,
      isLessThanOrEqualTo: isLessThanOrEqualTo,
      isGreaterThan: isGreaterThan,
      isGreaterThanOrEqualTo: isGreaterThanOrEqualTo,
      arrayContains: arrayContains,
      arrayContainsAny: arrayContainsAny,
      whereIn: whereIn,
      whereNotIn: whereNotIn,
      isNull: isNull,
    ),
    _inner.path,
    _check,
  );
}

// ignore: subtype_of_sealed_class
class RuleGatedQuery extends Fake implements Query<Map<String, dynamic>> {
  RuleGatedQuery(this._inner, this._path, this._check);

  final Query<Map<String, dynamic>> _inner;
  final String _path;
  final FirestoreRuleCheck _check;

  @override
  Query<Map<String, dynamic>> limit(int limit) =>
      RuleGatedQuery(_inner.limit(limit), _path, _check);

  @override
  Query<Map<String, dynamic>> orderBy(
    Object field, {
    bool descending = false,
  }) => RuleGatedQuery(
    _inner.orderBy(field, descending: descending),
    _path,
    _check,
  );

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    _check('list', _path, null);
    return _inner.get(options);
  }
}

// ignore: subtype_of_sealed_class
class RuleGatedDocument extends Fake
    implements DocumentReference<Map<String, dynamic>> {
  RuleGatedDocument(this._inner, this._check);

  final DocumentReference<Map<String, dynamic>> _inner;
  final FirestoreRuleCheck _check;

  @override
  String get id => _inner.id;

  @override
  String get path => _inner.path;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) =>
      RuleGatedCollection(_inner.collection(collectionPath), _check);

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([
    GetOptions? options,
  ]) async {
    _check('get', _inner.path, null);
    return _inner.get(options);
  }

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    _check('set', _inner.path, data);
    return _inner.set(data, options);
  }

  @override
  Future<void> update(Map<Object, Object?> data) async {
    _check('update', _inner.path, {
      for (final entry in data.entries) entry.key.toString(): entry.value,
    });
    return _inner.update(data);
  }

  @override
  Future<void> delete() async {
    _check('delete', _inner.path, null);
    return _inner.delete();
  }
}
