// C8: Global Catalog Browse — clean, low-noise product registry structure
// ported from develop (no stacked scope/category badges, no irrelevant personal
// expiry chips or 0-stock badges). Gated behind sharedCatalog remote config.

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

const GLOBAL_PRODUCTS = [
  { name: 'Oatly Havredrikk 1 l', meta: 'Oat drink · GTIN 7394376616013', glyph: 'local_drink', action: 'open-not-owned' },
  { name: 'TINE Lettmelk 1 l', meta: 'Skimmed milk · GTIN 7038010000898', glyph: 'local_drink', action: 'open-linked' },
  { name: 'Jarlsberg 700 g', meta: 'Cheese · GTIN 7038010012345', glyph: 'egg_alt', action: 'open-linked' },
  { name: 'Prior Egg Frittgående M/L', meta: '12 pc · GTIN 7039610001025', glyph: 'egg_alt', action: 'open-linked' },
];

export default {
  title: 'Global Catalog',
  design: 'C8',
  states: {
    products: { label: 'Products directory', mode: 'products', variants: ['compact-light', 'medium-light', 'expanded-light', 'medium-dark'] },
    empty: { label: 'No GTIN match', mode: 'empty', variants: ['compact-light'] },
  },
  render({ mode, c, size }) {
    const content =
      mode === 'empty'
        ? [
            c.searchFilter({ placeholder: 'Search products or barcode', query: '7038019999999', result: '0 matches' }),
            c.statePanel({
              kind: 'empty',
              icon: 'public_off',
              title: 'No matching product',
              text: 'Add it to your personal inventory now.',
              actions: [{ label: 'Create personal item', icon: 'add', action: 'add-manual' }],
            }),
          ]
        : [
            c.searchFilter({
              placeholder: 'Search products or barcode',
              sort: 'Name',
            }),
            c.section({
              title: 'Product registry',
              count: `${GLOBAL_PRODUCTS.length}`,
              children: c.list({
                items: GLOBAL_PRODUCTS.map((p) => c.productRow({ ...p, trailing: 'chevron' })),
              }),
            }),
          ];

    return c.adaptiveShell({
      mode: 'catalog',
      modes: MODES,
      secondaryModes: SECONDARY_MODES,
      actionSettings: 'open-settings',
      actionToggleFab: 'toggle-fab',
      title: 'Product registry',
      omitTitle: true,
      crumbs: [{ label: 'Dashboard', action: 'mode-dashboard' }, { label: 'Product registry' }],
      headerActions: size === 'expanded'
        ? [c.button({ kind: 'tonal', icon: 'qr_code_scanner', label: 'Scan barcode', action: 'scan-gtin' })]
        : null,
      fabAction: { icon: 'qr_code_scanner', label: 'Scan', action: 'scan-gtin' },
      children: content,
    });
  },
};
