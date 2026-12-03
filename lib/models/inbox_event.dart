/// One document of the ADR 0005 inbox, as the activity feed reads it.
class InboxEvent {
  /// Document id: `source:provider:externalId`.
  final String id;
  final String source;

  /// When the inbox got it; the local time while a write is still pending.
  final DateTime receivedAt;
  final DateTime occurredAt;
  final Map<String, dynamic> payload;

  const InboxEvent({
    required this.id,
    required this.source,
    required this.receivedAt,
    required this.occurredAt,
    this.payload = const {},
  });
}
