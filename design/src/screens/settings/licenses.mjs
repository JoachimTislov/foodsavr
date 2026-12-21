// Open-source licenses page (F12), opened from the About section in Settings.
// Option A: dedicated /settings/licenses route with search, SPDX filter chips,
// and adaptive layout (drill-down page on compact/medium; split master-detail
// on expanded >= 840 so users can scan packages and read notices side by side).

const RAIL_MODES = [
  { id: 'dashboard', label: 'Dashboard', icon: 'home_outlined', selectedIcon: 'home', action: 'mode-dashboard' },
  { id: 'shopping', label: 'Shopping', icon: 'shopping_cart_outlined', selectedIcon: 'shopping_cart', count: 3, action: 'mode-shopping' },
  { id: 'expiry', label: 'Expiry', icon: 'schedule', selectedIcon: 'schedule', count: 4, tone: 'caution', action: 'mode-expiry' },
  { id: 'inventory', label: 'Inventory', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2', count: 24, action: 'mode-inventory' },
];

const SECONDARY_MODES = [
  { id: 'activity', label: 'Activity', icon: 'history', selectedIcon: 'history', count: 3, action: 'mode-activity' },
];

const PACKAGES = [
  { id: 'flutter', name: 'flutter', version: '3.32.0', notices: '1 license', license: 'BSD-3-Clause' },
  { id: 'go_router', name: 'go_router', version: '18.2.1', notices: '1 license', license: 'BSD-3-Clause', action: 'open-go-router' },
  { id: 'cloud_firestore', name: 'cloud_firestore', version: '6.10.2', notices: '1 license', license: 'BSD-3-Clause', action: 'open-go-router' },
  { id: 'firebase_core', name: 'firebase_core', version: '4.15.2', notices: '1 license', license: 'BSD-3-Clause' },
  { id: 'firebase_auth', name: 'firebase_auth', version: '6.7.1', notices: '1 license', license: 'BSD-3-Clause' },
  { id: 'easy_localization', name: 'easy_localization', version: '3.0.0', notices: '1 license', license: 'MIT' },
  { id: 'openfoodfacts', name: 'openfoodfacts', version: '3.32.0', notices: '1 license', license: 'Apache-2.0' },
  { id: 'mobile_scanner', name: 'mobile_scanner', version: '7.5.1', notices: '1 license', license: 'BSD-3-Clause' },
  { id: 'receipt_recognition', name: 'receipt_recognition', version: '0.2.9', notices: '1 license', license: 'MIT' },
  { id: 'get_it', name: 'get_it', version: '9.2.0', notices: '1 license', license: 'MIT' },
];

const FIREBASE_MATCHES = [
  { id: 'cloud_firestore', name: 'cloud_firestore', version: '6.10.2', notices: '1 license', license: 'BSD-3-Clause', action: 'open-go-router' },
  { id: 'firebase_app_check', name: 'firebase_app_check', version: '0.4.3', notices: '1 license', license: 'BSD-3-Clause' },
  { id: 'firebase_auth', name: 'firebase_auth', version: '6.7.1', notices: '1 license', license: 'BSD-3-Clause' },
  { id: 'firebase_core', name: 'firebase_core', version: '4.15.2', notices: '1 license', license: 'BSD-3-Clause' },
];

const GO_ROUTER_NOTICE = {
  name: 'go_router',
  version: '18.2.1',
  license: 'BSD-3-Clause',
  holder: 'Copyright 2013 The Flutter Authors',
  actionCopy: 'copy-license',
  paragraphs: [
    'Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:',
    '1. Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.',
    '2. Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.',
    '3. Neither the name of Google Inc. nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.',
    'THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED.',
  ],
  source: 'Loaded lazily from Flutter LicenseRegistry (pubspec.lock)',
};

export default {
  title: 'Open-source licenses',
  design: 'F12',
  states: {
    list: {
      label: 'Package list (split master-detail on expanded)',
      view: 'list',
      variants: ['compact-light', 'medium-light', 'medium-dark', 'expanded-light'],
    },
    filtered: {
      label: 'Filtered by search and license type',
      view: 'filtered',
      variants: ['compact-light', 'medium-light'],
    },
    detail: {
      label: 'Single package verbatim license text',
      view: 'detail',
      variants: ['compact-light', 'medium-light', 'medium-dark'],
    },
  },
  render({ view, c, size }) {
    if (view === 'detail') {
      const detailCrumbs =
        size === 'compact'
          ? [
              { label: 'Settings', action: 'back-settings' },
              { label: 'Licenses', action: 'back-licenses' },
              { label: 'go_router' },
            ]
          : [
              { label: 'Dashboard', action: 'mode-dashboard' },
              { label: 'Settings', action: 'back-settings' },
              { label: 'Open-source licenses', action: 'back-licenses' },
              { label: 'go_router' },
            ];
      return c.adaptiveShell({
        mode: 'settings',
        modes: RAIL_MODES,
        secondaryModes: SECONDARY_MODES,
        showFab: false,
        crumbs: detailCrumbs,
        title: 'go_router',
        subtitle: 'v18.2.1 · BSD-3-Clause · Copyright 2013 The Flutter Authors',
        headerActions: c.button({ kind: 'outlined', icon: 'content_copy', label: 'Copy text', action: 'copy-license' }),
        actionSettings: 'back-settings',
        children: [
          c.section({
            title: 'License notice',
            children: c.licenseText({ ...GO_ROUTER_NOTICE, hideTitle: true, actionCopy: null }),
          }),
        ],
      });
    }

    const isFiltered = view === 'filtered';
    const items = isFiltered ? FIREBASE_MATCHES : PACKAGES;
    const isExpanded = size === 'expanded';

    const search = c.searchFilter({
      placeholder: 'Search packages or license',
      query: isFiltered ? 'firebase' : '',
      focus: isFiltered,
      result: isFiltered ? '4 of 42 packages matching "firebase" (BSD-3-Clause)' : '',
      action: 'filter-licenses',
      actionClear: 'clear-filter',
      filters: [
        { label: 'All', count: 42, selected: !isFiltered, action: 'clear-filter' },
        { label: 'BSD-3-Clause', count: 23, selected: isFiltered, action: 'filter-licenses' },
        { label: 'MIT', count: 16, action: 'filter-licenses' },
        { label: 'Apache-2.0', count: 3, action: 'filter-licenses' },
      ],
    });

    const listCard = c.section({
      title: isFiltered ? 'Matching packages' : 'Third-party packages',
      count: isFiltered ? '4' : '42',
      children: c.layout({
        kind: 'stack',
        gap: 'item',
        children: [
          search,
          c.list({
            items: items.map((pkg) =>
              c.licenseRow({
                ...pkg,
                selected: isExpanded && pkg.id === 'go_router',
                chevron: !isExpanded,
              }),
            ),
            footer: isFiltered
              ? ''
              : c.button({ kind: 'text', label: 'Showing 10 of 42 packages', action: 'open-go-router' }),
          }),
        ],
      }),
    });

    const body = isExpanded
      ? c.layout({
          kind: 'split',
          side: '440px',
          gap: 'section',
          children: [
            listCard,
            c.section({
              title: 'License notice',
              children: c.licenseText(GO_ROUTER_NOTICE),
            }),
          ],
        })
      : listCard;

    return c.adaptiveShell({
      mode: 'settings',
      modes: RAIL_MODES,
      secondaryModes: SECONDARY_MODES,
      showFab: false,
      crumbs: [
        { label: 'Dashboard', action: 'mode-dashboard' },
        { label: 'Settings', action: 'back-settings' },
        { label: 'Open-source licenses' },
      ],
      title: 'Open-source licenses',
      subtitle: '42 Flutter & Dart packages bundled in LettMat v1.12.13',
      actionSettings: 'back-settings',
      children: [body],
    });
  },
};
