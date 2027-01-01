// Mode switcher settings states (F13): configuring which predefined and
// saved-view custom modes appear in the floating mode-fab (compact & medium)
// and left rail (expanded), their order, and floating button edge preference.

const RAIL_MODES = [
  { id: 'dashboard', label: 'Dashboard', icon: 'home_outlined', selectedIcon: 'home', action: 'mode-dashboard' },
  { id: 'shopping', label: 'Shopping', icon: 'shopping_cart_outlined', selectedIcon: 'shopping_cart', count: 3, action: 'mode-shopping' },
  { id: 'expiry', label: 'Expiry', icon: 'schedule', selectedIcon: 'schedule', count: 4, tone: 'caution', action: 'mode-expiry' },
  { id: 'inventory', label: 'Inventory', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2', count: 24, action: 'mode-inventory' },
  { id: 'products', label: 'Products', icon: 'widgets_outlined', selectedIcon: 'widgets', count: 6, action: 'mode-products' },
];

const SECONDARY_MODES = [
  { id: 'activity', label: 'Activity', icon: 'history', selectedIcon: 'history', count: 3, action: 'mode-activity' },
];

function defaultRows(c) {
  return [
    c.modeConfigRow({
      icon: 'home',
      label: 'Dashboard',
      subtitle: 'Home root · always first when 2+ modes are active',
      badge: 'Root',
      pinned: true,
    }),
    c.modeConfigRow({
      icon: 'shopping_cart',
      label: 'Shopping',
      subtitle: 'To buy & suggested items',
      on: true,
      first: true,
      actionToggle: 'go-single-mode',
      actionDown: 'go-customized',
    }),
    c.modeConfigRow({
      icon: 'schedule',
      label: 'Expiry',
      subtitle: 'Expired & next 3 days',
      on: true,
      actionToggle: 'go-single-mode',
      actionUp: 'go-customized',
      actionDown: 'go-customized',
    }),
    c.modeConfigRow({
      icon: 'inventory_2',
      label: 'Inventory',
      subtitle: 'All tracked items by location',
      on: true,
      actionToggle: 'go-single-mode',
      actionUp: 'go-customized',
      actionDown: 'go-customized',
    }),
    c.modeConfigRow({
      icon: 'widgets',
      label: 'Products',
      subtitle: 'Your base products · read-only stock badge, no expiry filters',
      on: true,
      actionToggle: 'go-single-mode',
      actionUp: 'go-customized',
      actionDown: 'go-customized',
    }),
    c.modeConfigRow({
      icon: 'history',
      label: 'Activity',
      subtitle: 'Hidden from primary switcher; stays under More views',
      on: false,
      last: true,
      actionToggle: 'go-customized',
      actionUp: 'go-customized',
    }),
  ];
}

function customizedRows(c) {
  return [
    c.modeConfigRow({
      icon: 'home',
      label: 'Dashboard',
      subtitle: 'Home root · always first when 2+ modes are active',
      badge: 'Root',
      pinned: true,
    }),
    c.modeConfigRow({
      icon: 'inventory_2',
      label: 'Inventory',
      subtitle: 'Moved first · all tracked items',
      on: true,
      first: true,
      actionToggle: 'go-default',
      actionDown: 'go-default',
    }),
    c.modeConfigRow({
      icon: 'shopping_cart',
      label: 'Shopping',
      subtitle: 'To buy & suggested items',
      on: true,
      actionToggle: 'go-default',
      actionUp: 'go-default',
      actionDown: 'go-default',
    }),
    c.modeConfigRow({
      icon: 'widgets',
      label: 'Products',
      subtitle: 'Base products with read-only stock summary',
      on: true,
      actionToggle: 'go-default',
      actionUp: 'go-default',
      actionDown: 'go-default',
    }),
    c.modeConfigRow({
      icon: 'ac_unit',
      label: 'Freezer stock',
      subtitle: 'Inventory · Freezer · Sort: Expiry',
      badge: 'Custom',
      badgeTone: 'custom',
      custom: true,
      on: true,
      actionEdit: 'open-add-custom',
      actionToggle: 'go-default',
      actionUp: 'go-default',
      actionDown: 'go-default',
    }),
    c.modeConfigRow({
      icon: 'history',
      label: 'Activity',
      subtitle: 'Pinned to primary switcher',
      on: true,
      last: true,
      actionToggle: 'go-default',
      actionUp: 'go-default',
    }),
    c.modeConfigRow({
      icon: 'schedule',
      label: 'Expiry',
      subtitle: 'Expiry tracking module is turned off in Functionality',
      badge: 'Module off',
      badgeTone: 'warn',
      moduleOff: true,
      actionEnableModule: 'back-settings',
    }),
  ];
}

function singleModeRows(c) {
  return [
    c.modeConfigRow({
      icon: 'inventory_2',
      label: 'Inventory',
      subtitle: 'Last remaining mode · opens directly as home',
      badge: 'Sole mode',
      on: true,
      lastActive: true,
      orderable: false,
    }),
    c.modeConfigRow({
      icon: 'shopping_cart',
      label: 'Shopping',
      subtitle: 'Off · turn on to restore the mode switcher',
      on: false,
      orderable: false,
      actionToggle: 'go-default',
    }),
    c.modeConfigRow({
      icon: 'schedule',
      label: 'Expiry',
      subtitle: 'Off · turn on to restore the mode switcher',
      on: false,
      orderable: false,
      actionToggle: 'go-default',
    }),
    c.modeConfigRow({
      icon: 'widgets',
      label: 'Products',
      subtitle: 'Off · turn on to restore the mode switcher',
      on: false,
      orderable: false,
      actionToggle: 'go-default',
    }),
    c.modeConfigRow({
      icon: 'history',
      label: 'Activity',
      subtitle: 'Off · stays hidden from switcher',
      on: false,
      orderable: false,
      actionToggle: 'go-default',
    }),
  ];
}

function customModeSheet(c) {
  return c.sheet({
    title: 'Add custom mode',
    subtitle: 'Saves a filtered view of Inventory, Shopping or Expiry (up to 3 custom modes).',
    actionClose: 'close-custom',
    children: c.layout({
      kind: 'stack',
      gap: 'item',
      children: [
        c.searchFilter({
          icon: 'label_outline',
          placeholder: 'Mode name',
          query: 'Freezer stock',
          focus: true,
        }),
        c.layout({
          kind: 'stack',
          gap: 'tight',
          children: [
            c.text({ kind: 'overline', muted: true, text: 'Base view' }),
            c.segmented({
              ariaLabel: 'Base view',
              options: [
                { label: 'Inventory', selected: true },
                { label: 'Shopping' },
                { label: 'Expiry' },
              ],
            }),
          ],
        }),
        c.layout({
          kind: 'stack',
          gap: 'tight',
          children: [
            c.text({ kind: 'overline', muted: true, text: 'Location filter' }),
            c.layout({
              kind: 'row',
              gap: 'tight',
              children: [
                c.chip({ label: 'All locations' }),
                c.chip({ label: 'Fridge' }),
                c.chip({ label: 'Freezer', selected: true }),
                c.chip({ label: 'Pantry' }),
              ],
            }),
          ],
        }),
        c.layout({
          kind: 'stack',
          gap: 'tight',
          children: [
            c.text({ kind: 'overline', muted: true, text: 'Icon' }),
            c.layout({
              kind: 'row',
              gap: 'tight',
              children: [
                c.chip({ label: 'Snowflake', icon: 'ac_unit', selected: true }),
                c.chip({ label: 'Fridge', icon: 'kitchen' }),
                c.chip({ label: 'Cart', icon: 'shopping_cart' }),
                c.chip({ label: 'Star', icon: 'star_outline' }),
              ],
            }),
          ],
        }),
      ],
    }),
    actions: [
      { kind: 'outlined', label: 'Cancel', action: 'close-custom' },
      { label: 'Add mode', action: 'save-custom' },
    ],
  });
}

export default {
  title: 'Mode switcher settings',
  design: 'F13',
  states: {
    default: {
      label: 'Predefined modes, order & FAB edge',
      variant: 'default',
      variants: ['compact-light', 'medium-light', 'medium-dark', 'expanded-light'],
    },
    customized: {
      label: 'Reordered with custom saved-view mode & module-off state',
      variant: 'customized',
      variants: ['compact-light', 'medium-light', 'expanded-light'],
    },
    'add-custom': {
      label: 'Add custom mode sheet / dialog',
      variant: 'add-custom',
      fit: true,
      variants: ['compact-light', 'medium-light', 'medium-dark'],
    },
    'single-mode': {
      label: 'Only 1 mode enabled (switcher auto-hides)',
      variant: 'single-mode',
      variants: ['compact-light', 'medium-light'],
    },
  },
  render({ variant, c, size }) {
    const isExpanded = size === 'expanded';
    const isCustomized = variant === 'customized';
    const isSingle = variant === 'single-mode';
    const showSheet = variant === 'add-custom';

    const rows = isSingle ? singleModeRows(c) : isCustomized ? customizedRows(c) : defaultRows(c);

    const subtitle = isExpanded
      ? 'Controls the left navigation rail on wide screens and the floating button on phones & tablets'
      : 'Choose which modes appear in the floating button and in what order';

    const listSubtitle = isSingle
      ? '1 active · floating button hidden'
      : isCustomized
        ? '6 active · 1 custom · 1 module off'
        : '5 active · drag or use arrows to reorder';

    const notice = isSingle
      ? c.text({
          kind: 'caption',
          muted: true,
          text: 'Only Inventory is active, so it opens directly as home and the floating switcher hides. Turn on another mode to restore Dashboard.',
        })
      : '';

    const modesCard = c.section({
      title: 'Modes & order',
      subtitle: listSubtitle,
      trailing: isCustomized
        ? c.button({ kind: 'text', label: 'Reset order', action: 'go-default' })
        : '',
      children: c.layout({
        kind: 'stack',
        gap: 'item',
        children: [
          notice,
          c.list({ items: rows }),
          c.layout({
            kind: 'row',
            gap: 'item',
            children: [
              c.button({
                kind: 'outlined',
                icon: 'add',
                label: isCustomized ? 'Add custom mode (1 of 3)' : 'Add custom mode',
                action: 'open-add-custom',
              }),
            ],
          }),
        ],
      }),
    });

    const prefsCard = c.section({
      title: 'Behavior & placement',
      children: c.layout({
        kind: 'stack',
        gap: 'item',
        children: [
          c.layout({
            kind: 'spread',
            gap: 'item',
            children: [
              c.layout({
                kind: 'stack',
                gap: 'none',
                children: [
                  c.text({ kind: 'subtitle', text: 'Floating button side' }),
                  c.text({
                    kind: 'caption',
                    muted: true,
                    text: isExpanded
                      ? 'Applies on phones & tablets (wide screens use the left rail)'
                      : 'Match your preferred thumb edge',
                  }),
                ],
              }),
              c.segmented({
                ariaLabel: 'Floating button side',
                options: [
                  { label: 'Left', action: 'fab-left' },
                  { label: 'Right', selected: true, action: 'fab-right' },
                ],
              }),
            ],
          }),
          c.layout({
            kind: 'spread',
            gap: 'item',
            children: [
              c.layout({
                kind: 'stack',
                gap: 'none',
                children: [
                  c.text({ kind: 'subtitle', text: 'Start app on' }),
                  c.text({ kind: 'caption', muted: true, text: 'Initial mode when opening LettMat' }),
                ],
              }),
              c.segmented({
                ariaLabel: 'Start mode',
                options: [
                  { label: 'Dashboard', selected: true, action: 'start-dashboard' },
                  { label: 'Last used', action: 'start-last' },
                ],
              }),
            ],
          }),
        ],
      }),
    });

    const shell = c.adaptiveShell({
      mode: 'settings',
      modes: RAIL_MODES,
      secondaryModes: SECONDARY_MODES,
      showFab: false,
      crumbs: [
        { label: 'Dashboard', action: 'mode-dashboard' },
        { label: 'Settings', action: 'back-settings' },
        { label: 'Mode switcher' },
      ],
      title: 'Mode switcher',
      subtitle,
      actionSettings: 'back-settings',
      children: [modesCard, prefsCard],
    });

    return showSheet ? `${shell}${customModeSheet(c)}` : shell;
  },
};
