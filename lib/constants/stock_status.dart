/// Status of a stock batch's expiry, within the owner's expiring-soon
/// window.
///
/// The window itself is an owner preference, so the status is derived where
/// the window is known, never stored. Its color, icon and message live in
/// `lib/widgets/product/product_status_style.dart`.
enum ProductStatus { fresh, expiringSoon, expired }
