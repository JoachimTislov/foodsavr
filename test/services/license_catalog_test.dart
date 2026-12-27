import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/services/license_catalog.dart';

class _Entry extends LicenseEntry {
  _Entry(this.packages, this._text);

  @override
  final Iterable<String> packages;
  final String _text;

  @override
  Iterable<LicenseParagraph> get paragraphs => [LicenseParagraph(_text, 0)];
}

const _mit =
    'MIT License\n\nPermission is hereby granted, free of charge, to any person obtaining a copy.';
const _bsd3 =
    'Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:\nNeither the name of the copyright holder nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.';
const _apache =
    'Apache License\nVersion 2.0, January 2004\nhttp://www.apache.org/licenses/';

void main() {
  test('groups notices by package and classifies SPDX identifiers', () {
    final catalog = LicenseCatalog.fromEntries([
      _Entry(const ['go_router'], _bsd3),
      _Entry(const ['easy_localization'], _mit),
      _Entry(const ['openfoodfacts'], _apache),
    ]);

    expect(catalog.map((item) => item.name), [
      'easy_localization',
      'go_router',
      'openfoodfacts',
    ]);
    expect(
      catalog.singleWhere((item) => item.name == 'go_router').spdx,
      'BSD-3-Clause',
    );
    expect(
      catalog.singleWhere((item) => item.name == 'easy_localization').spdx,
      'MIT',
    );
    expect(
      catalog.singleWhere((item) => item.name == 'openfoodfacts').spdx,
      'Apache-2.0',
    );
  });

  test('search and SPDX chips keep only matching packages', () {
    final catalog = LicenseCatalog.fromEntries([
      _Entry(const ['firebase_core'], _bsd3),
      _Entry(const ['firebase_auth'], _bsd3),
      _Entry(const ['get_it'], _mit),
    ]);

    expect(
      LicenseCatalog.filter(
        catalog,
        query: 'firebase',
      ).map((item) => item.name),
      ['firebase_auth', 'firebase_core'],
    );
    expect(
      LicenseCatalog.filter(catalog, spdx: 'MIT').map((item) => item.name),
      ['get_it'],
    );
    expect(
      LicenseCatalog.filter(
        catalog,
        query: 'firebase',
        spdx: 'BSD-3-Clause',
      ).map((item) => item.name),
      ['firebase_auth', 'firebase_core'],
    );
  });
}
