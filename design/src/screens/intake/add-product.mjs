// A3: Add Product & Unified Scan — combines develop's clean camera-denied
// lookup + compact manual form with target's session history & flexible
// multi-mode scanner (Barcode | Receipt | Expiry).

const MODES = [
  { id: 'dashboard', label: 'Dashboard', icon: 'dashboard_outlined', selectedIcon: 'dashboard', action: 'mode-dashboard' },
  { id: 'shopping', label: 'Shopping', icon: 'shopping_cart_outlined', selectedIcon: 'shopping_cart', count: 3, action: 'mode-shopping' },
  { id: 'expiry', label: 'Expiry', icon: 'schedule', selectedIcon: 'schedule', count: 3, tone: 'caution', action: 'mode-expiry' },
  { id: 'inventory', label: 'Inventory', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2', count: 24, action: 'mode-inventory' },
];

const SECONDARY_MODES = [
  { id: 'activity', label: 'Activity', icon: 'history', selectedIcon: 'history', action: 'mode-activity' },
  { id: 'catalog', label: 'Catalog', icon: 'public', selectedIcon: 'public', action: 'mode-catalog' },
];

const CATALOG_HITS = [
  { name: 'TINE Lettmelk 1,2%', meta: '1 l · GTIN 7038010000836', glyph: 'local_drink', location: 'Fridge' },
  { name: 'Oatly Havredrikk', meta: '1 l · GTIN 7394376616228', glyph: 'local_drink', location: 'Fridge' },
  { name: 'TINE Helmelk 3,5%', meta: '1 l · GTIN 7038010000218', glyph: 'local_drink', location: 'Fridge' },
];

export default {
  title: 'Add product & scan',
  design: 'A3',
  states: {
    scan: { label: 'Unified scan (Barcode / Receipt / Expiry)', mode: 'scan', variants: ['compact-light', 'medium-light', 'expanded-light'] },
    'catalog-search': { label: 'Search product lookup', mode: 'catalog-search', variants: ['compact-light', 'medium-light', 'expanded-light', 'medium-dark'] },
    manual: { label: 'Manual create', mode: 'manual', variants: ['compact-light', 'medium-light'] },
    'camera-denied': { label: 'Camera denied fallback', mode: 'camera-denied', variants: ['compact-light'] },
  },
  render({ mode, c, size }) {
    const wide = size === 'expanded';
    const switcher = c.segmented({
      ariaLabel: 'Add method',
      options: [
        { label: 'Scan', icon: 'qr_code_scanner', selected: mode === 'scan' || mode === 'camera-denied', action: 'tab-scan' },
        { label: 'Search', icon: 'search', selected: mode === 'catalog-search', action: 'tab-catalog' },
        { label: 'Manual', icon: 'edit', selected: mode === 'manual', action: 'tab-manual' },
      ],
    });

    let body = [];
    if (mode === 'scan') {
      const scanModeToggle = c.layout({
        kind: 'row',
        gap: 'item',
        children: [
          c.chip({ kind: 'filter', icon: 'qr_code_scanner', label: 'Barcode', selected: true, action: 'scan-barcode' }),
          c.chip({ kind: 'filter', icon: 'receipt_long', label: 'Receipt', action: 'scan-receipt' }),
          c.chip({ kind: 'filter', icon: 'event', label: 'Expiry date', action: 'scan-expiry' }),
        ],
      });
      const camPanel = c.statePanel({
        kind: 'empty',
        icon: 'qr_code_scanner',
        title: 'Point camera at barcode, receipt or date',
        text: 'Switch scan type anytime; multi-scan keeps items in your session below.',
        actions: [
          { label: 'Scan barcode: TINE Lettmelk', icon: 'check_circle', action: 'scan-match' },
        ],
      });
      const recent = c.section({
        title: 'Scanned in this session',
        count: '2',
        children: c.list({
          items: [
            c.productRow({ name: 'TINE Lettmelk 1 l', meta: '1 pc', glyph: 'local_drink', location: 'Fridge', days: 7, action: 'open-personal', trailing: 'chevron' }),
            c.productRow({ name: 'Jarlsberg 700 g', meta: '1 pc', glyph: 'egg_alt', location: 'Fridge', days: 30, action: 'open-personal', trailing: 'chevron' }),
          ],
        }),
      });
      body = wide
        ? [switcher, scanModeToggle, c.layout({ kind: 'split', gap: 'section', side: '360px', children: [camPanel, recent] })]
        : [switcher, scanModeToggle, camPanel, recent];
    } else if (mode === 'catalog-search') {
      body = [
        switcher,
        c.searchFilter({
          placeholder: 'Barcode or product name',
          query: 'melk',
          result: '3 matches',
        }),
        c.section({
          title: 'Matches',
          count: '3',
          children: c.list({
            items: CATALOG_HITS.map((item) =>
              c.productRow({
                ...item,
                action: 'open-catalog-product',
                trailing: 'chevron',
              }),
            ),
            footer: c.button({ kind: 'text', icon: 'add', label: 'Add without barcode', action: 'tab-manual' }),
          }),
        }),
      ];
    } else if (mode === 'manual') {
      body = [
        switcher,
        c.section({
          title: 'New product',
          trailing: c.button({ kind: 'text', icon: 'auto_awesome', label: 'Essentials', action: 'browse-essentials' }),
          children: [
            c.factList({
              facts: [
                { label: 'Product Name', value: 'Hjemmelaget tomatsaus' },
                { label: 'Description', value: 'Homemade sauce, 500 ml jar' },
                { label: 'Category', value: 'Prepared meal' },
                { label: 'Storage', value: 'Freezer' },
              ],
            }),
            c.layout({
              kind: 'spread',
              gap: 'item',
              children: [
                c.button({ kind: 'outlined', icon: 'document_scanner', label: 'Scan expiry', action: 'scan-expiry' }),
                c.button({ kind: 'text', icon: 'add', label: 'Date stock', action: 'date-stock' }),
              ],
            }),
            c.stepper({ label: 'Units without a date', value: 2, actionMinus: 'qty-down', actionPlus: 'qty-up' }),
          ],
        }),
      ];
    } else {
      body = [
        switcher,
        c.statePanel({
          kind: 'error',
          icon: 'no_photography',
          title: 'Camera permission denied',
          text: 'Allow camera in device or browser settings, or enter a barcode or product name below.',
          actions: [
            { label: 'Try again', icon: 'refresh', action: 'retry-camera' },
            { kind: 'outlined', label: 'Enter manually', icon: 'edit', action: 'tab-manual' },
          ],
        }),
        c.searchFilter({ placeholder: 'Barcode or product name' }),
      ];
    }

    return c.adaptiveShell({
      mode: 'inventory',
      modes: MODES,
      secondaryModes: SECONDARY_MODES,
      showFab: false,
      actionSettings: 'open-settings',
      title: 'Add product',
      omitTitle: true,
      crumbs: [
        { label: 'Dashboard', action: 'mode-dashboard' },
        { label: 'Inventory', action: 'mode-inventory' },
        { label: 'Add product' },
      ],
      actionBar: mode === 'manual'
        ? c.actionBar({
            buttons: [
              { kind: 'outlined', label: 'Cancel', action: 'cancel' },
              { label: 'Add Product', action: 'save-manual' },
            ],
          })
        : null,
      children: body,
    });
  },
};
