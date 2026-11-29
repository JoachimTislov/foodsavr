// Reading a scanned receipt (#193): loading, then review; error and offline
// keep the photo. Composes components only.

export default {
  title: 'Reading receipt',
  design: 'A5',
  states: {
    reading: { label: 'Reading', kind: 'loading', variants: ['compact-light'] },
    error: { label: 'Could not read', kind: 'error', variants: ['compact-light'] },
    offline: { label: 'Offline', kind: 'offline', variants: ['compact-light'] },
  },
  render({ kind, c, size }) {
    const panel = {
      loading: { kind: 'loading', icon: 'receipt_long', title: 'Reading your receipt', text: 'Rema 1000 Lade · 12 lines found so far', actions: [{ kind: 'outlined', label: 'Cancel', action: 'cancel' }, { label: 'Review now', action: 'review' }] },
      error: { kind: 'error', title: 'Could not read the receipt', text: 'The photo was too dark. Try again in better light, or type the items instead.', actions: [{ label: 'Try again', icon: 'refresh', action: 'retry' }, { kind: 'outlined', label: 'Type items', action: 'type-items' }] },
      offline: { kind: 'offline', title: 'Reading needs a connection', text: 'The photo is kept on this device and read when you are back online. You will get a notice to review it.', actions: [{ label: 'OK', action: 'cancel' }] },
    }[kind];
    return c.appShell({
      nav: size === 'compact' ? false : 'home',
      header: { title: 'Scan receipt', back: 'cancel', crumbs: [{ label: 'Dashboard', action: 'cancel' }, { label: 'Scan receipt' }] },
      children: [c.statePanel(panel)],
    });
  },
};
