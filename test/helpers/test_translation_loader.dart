import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/widgets.dart';

/// Loads real translations before a widget test's fake async zone.
class TestTranslationLoader extends AssetLoader {
  final Map<String, dynamic> _translations;

  TestTranslationLoader([String languageCode = 'en'])
    : _translations =
          jsonDecode(
                File(
                  'assets/translations/$languageCode.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async =>
      _translations;
}

/// Loads real translations for each requested locale without hitting
/// `rootBundle.loadString`'s 50 KB isolate threshold in widget tests.
class MultiLocaleTestTranslationLoader extends AssetLoader {
  final Map<String, Map<String, dynamic>> _byLanguage;

  MultiLocaleTestTranslationLoader([
    Iterable<String> languages = const ['en', 'nb'],
  ]) : _byLanguage = {
         for (final code in languages)
           code:
               jsonDecode(
                     File('assets/translations/$code.json').readAsStringSync(),
                   )
                   as Map<String, dynamic>,
       };

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async =>
      _byLanguage[locale.languageCode] ?? _byLanguage['en']!;
}
