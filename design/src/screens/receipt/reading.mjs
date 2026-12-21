// A5: Reading a scanned receipt (ported from stitch/next onto adaptiveShell).
// Loading, error, and offline states; offline keeps the photo on device.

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

export default {
  title: 'Scan receipt',
  design: 'A5',
  states: {
    reading: { label: 'Reading', kind: 'loading', variants: ['compact-light', 'medium-light'] },
    error: { label: 'Could not read', kind: 'error', variants: ['compact-light'] },
    offline: { label: 'Offline', kind: 'offline', variants: ['compact-light'] },
  },
  render({ kind, c }) {
    const panel = {
      loading: {
        kind: 'loading',
        icon: 'receipt_long',
        title: 'Reading your receipt',
        text: 'Rema 1000 Lade · 12 lines found so far',
        actions: [
          { kind: 'outlined', label: 'Cancel', action: 'cancel' },
          { label: 'Review now', action: 'review' },
        ],
      },
      error: {
        kind: 'error',
        title: 'Could not read the receipt',
        text: 'The photo was too dark. Try again in better light, or type the items instead.',
        actions: [
          { label: 'Try again', icon: 'refresh', action: 'retry' },
          { kind: 'outlined', label: 'Type items', action: 'type-items' },
        ],
      },
      offline: {
        kind: 'offline',
        title: 'Reading needs a connection',
        text: 'The photo is kept on this device and read when you are back online. You will get a notice to review it.',
        actions: [{ label: 'OK', action: 'cancel' }],
      },
    }[kind];

    return c.adaptiveShell({
      mode: 'dashboard',
      modes: MODES,
      secondaryModes: SECONDARY_MODES,
      showFab: false,
      actionSettings: 'open-settings',
      title: 'Scan receipt',
      subtitle: 'Rema 1000 Lade',
      crumbs: [{ label: 'Dashboard', action: 'cancel' }, { label: 'Scan receipt' }],
      children: [c.statePanel(panel)],
    });
  },
};
