import 'package:flutter_dotenv/flutter_dotenv.dart';

const remaTokenUrl = 'https://store.example/token';
const remaApiUrl = 'https://api.example';

/// Loads the Rema keys the client and token refresh read.
void loadRemaEnv() => dotenv.loadFromString(
  envString:
      '''
REMA_CLIENT_ID=test
REMA_REDIRECT_URL=https://app.example/callback
REMA_TOKEN_URL=$remaTokenUrl
REMA_REVOCATION_URL=https://store.example/revoke
REMA_API_URL=$remaApiUrl
REMA_API_SUB_KEY=sub-key
REMA_TRANSACTIONS=/transactions
''',
);
