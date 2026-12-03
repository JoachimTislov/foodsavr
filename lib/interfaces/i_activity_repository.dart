import '../models/inbox_event.dart';

/// A page of inbox events; [next] is null on the last page.
typedef InboxPage = ({List<InboxEvent> events, Object? next});

/// Reads the ADR 0005 inbox for the activity feed.
abstract class IActivityRepository {
  /// Up to [limit] events of [userId], newest first, after [cursor] (the
  /// [InboxPage.next] of the previous page).
  Future<InboxPage> page(String userId, {Object? cursor, int limit = 30});
}
