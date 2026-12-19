/// API keys from the environment (server / CLI). Never hard-code secrets.
library;

import 'dart:io';

String? envSecret(String? name) {
  if (name == null || name.isEmpty) return null;
  final value = Platform.environment[name]?.trim();
  if (value == null || value.isEmpty) return null;
  return value;
}
