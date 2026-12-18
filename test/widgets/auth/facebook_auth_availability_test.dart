import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/services/facebook_auth_availability.dart';

void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    if (dotenv.isInitialized) dotenv.clean();
  });

  test('offered only when the module and the credentials are both on', () {
    expect(
      facebookAuthOffered(moduleEnabled: true, credentialsConfigured: true),
      isTrue,
    );
    expect(
      facebookAuthOffered(moduleEnabled: false, credentialsConfigured: true),
      isFalse,
    );
    expect(
      facebookAuthOffered(moduleEnabled: true, credentialsConfigured: false),
      isFalse,
    );
  });

  test('android credentials match the gradle facebookConfigured check', () {
    expect(
      facebookAppCredentialsConfigured(appId: '12345', clientToken: 'token'),
      isTrue,
    );
    expect(
      facebookAppCredentialsConfigured(appId: 'abc', clientToken: 'token'),
      isFalse,
    );
    expect(
      facebookAppCredentialsConfigured(appId: '12345', clientToken: ' '),
      isFalse,
    );
    expect(
      facebookAppCredentialsConfigured(appId: '', clientToken: 'token'),
      isFalse,
    );
  });

  test('an android build without bundled credentials is unconfigured', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    dotenv.loadFromString(
      envString: 'FACEBOOK_APP_ID=\nFACEBOOK_CLIENT_TOKEN=\n',
    );
    expect(facebookCredentialsConfigured(), isFalse);
  });

  test('an android build with bundled credentials is configured', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    dotenv.loadFromString(
      envString: 'FACEBOOK_APP_ID=12345\nFACEBOOK_CLIENT_TOKEN=tok\n',
    );
    expect(facebookCredentialsConfigured(), isTrue);
  });

  test('other platforms ignore missing Facebook credentials', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    dotenv.loadFromString(envString: '', isOptional: true);
    expect(facebookCredentialsConfigured(), isTrue);
  });

  test('an uninitialized env does not hide Facebook', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(dotenv.isInitialized, isFalse);
    expect(facebookCredentialsConfigured(), isTrue);
  });
}
