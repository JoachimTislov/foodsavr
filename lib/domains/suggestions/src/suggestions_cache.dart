/// The one place the suggestions domain names its local-store scope and
/// cache keys (ADR 0013, #766).
///
/// The cache is owner-scoped (`scopeForOwner('suggestions', ownerId)`) and
/// replaceable: erasing it costs nothing but a rebuild. Both the adapter and
/// the portability handlers read these keys, so they are declared once here.
library;

/// The domain's owner-scoped prefix in the local key-value store.
const suggestionsScope = 'suggestions';

/// The key of the owner's cached shopping suggestions, a JSON document.
const shoppingSuggestionsCacheKey = 'shoppingSuggestions';

/// The key of the owner's cached learned shelf lives, a JSON document.
const shelfLivesCacheKey = 'shelfLives';
