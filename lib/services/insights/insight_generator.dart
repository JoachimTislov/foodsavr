/// Computes one insight for a user on read; nothing is persisted (ADR 0005).
/// Each insight (waste, later spend and forecasts) is one implementation with
/// its own data source.
abstract class InsightGenerator<T> {
  Future<T> generate(String userId);
}
