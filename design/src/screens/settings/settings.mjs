// Compact single-page Settings (F3) with merged Appearance (Theme + Language)
// and merged About (Changelog + Legal + Open-source licenses + Version).
// Recommended Option A: Open-source licenses sits as one row inside About and
// opens the dedicated /settings/licenses route (F12).

const RAIL_MODES = [
  { id: 'dashboard', label: 'Dashboard', icon: 'home_outlined', selectedIcon: 'home', action: 'mode-dashboard' },
  { id: 'shopping', label: 'Shopping', icon: 'shopping_cart_outlined', selectedIcon: 'shopping_cart', count: 3, action: 'mode-shopping' },
  { id: 'expiry', label: 'Expiry', icon: 'schedule', selectedIcon: 'schedule', count: 4, tone: 'caution', action: 'mode-expiry' },
  { id: 'inventory', label: 'Inventory', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2', count: 24, action: 'mode-inventory' },
];

const SECONDARY_MODES = [
  { id: 'activity', label: 'Activity', icon: 'history', selectedIcon: 'history', count: 3, action: 'mode-activity' },
];

export default {
  title: 'Settings (single-page)',
  design: 'F3',
  states: {
    default: {
      label: 'Compact single-page Settings with About licenses row',
      variants: ['compact-light', 'medium-light', 'medium-dark', 'expanded-light'],
    },
  },
  render({ c }) {
    const accountSection = c.section({
      title: 'Account',
      trailing: c.button({ kind: 'text', label: 'Sign out', action: 'sign-out' }),
      children: c.layout({
        kind: 'stack',
        gap: 'item',
        children: [
          c.factList({
            facts: [
              { label: 'Signed in as', value: 'Joachim · joachim@example.com' },
              { label: 'Plan', value: 'Household beta' },
            ],
          }),
          c.layout({
            kind: 'row',
            gap: 'item',
            children: [
              c.button({ kind: 'text', icon: 'delete_outline', label: 'Delete account', danger: true, action: 'delete-account' }),
            ],
          }),
        ],
      }),
    });

    const appearanceSection = c.section({
      title: 'Appearance',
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
                  c.text({ kind: 'subtitle', text: 'Theme' }),
                  c.text({ kind: 'caption', muted: true, text: 'Follows device setting' }),
                ],
              }),
              c.segmented({
                ariaLabel: 'Theme mode',
                options: [
                  { label: 'System', selected: true, action: 'theme-system' },
                  { label: 'Light', action: 'theme-light' },
                  { label: 'Dark', action: 'theme-dark' },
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
                  c.text({ kind: 'subtitle', text: 'Language' }),
                  c.text({ kind: 'caption', muted: true, text: 'App labels and dates' }),
                ],
              }),
              c.segmented({
                ariaLabel: 'App language',
                options: [
                  { label: 'English', selected: true, action: 'lang-en' },
                  { label: 'Norsk', action: 'lang-nb' },
                ],
              }),
            ],
          }),
        ],
      }),
    });

    const modeSwitcherSection = c.section({
      title: 'Mode switcher',
      subtitle: '4 active · floating button & rail',
      trailing: c.button({ kind: 'text', label: 'Customize', action: 'open-mode-switcher' }),
      children: c.layout({
        kind: 'stack',
        gap: 'item',
        children: [
          c.list({
            items: [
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
                actionToggle: 'open-mode-switcher',
                actionDown: 'open-mode-switcher',
              }),
              c.modeConfigRow({
                icon: 'schedule',
                label: 'Expiry',
                subtitle: 'Expired & next 3 days',
                on: true,
                actionToggle: 'open-mode-switcher',
                actionUp: 'open-mode-switcher',
                actionDown: 'open-mode-switcher',
              }),
              c.modeConfigRow({
                icon: 'inventory_2',
                label: 'Inventory',
                subtitle: 'All tracked items by location',
                on: true,
                actionToggle: 'open-mode-switcher',
                actionUp: 'open-mode-switcher',
                actionDown: 'open-mode-switcher',
              }),
              c.modeConfigRow({
                icon: 'history',
                label: 'Activity',
                subtitle: 'Shown under More views when off',
                on: false,
                last: true,
                actionToggle: 'open-mode-switcher',
                actionUp: 'open-mode-switcher',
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
                  c.text({ kind: 'subtitle', text: 'Floating button side' }),
                  c.text({ kind: 'caption', muted: true, text: 'Compact & medium screens only' }),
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
            kind: 'row',
            gap: 'item',
            children: [
              c.button({ kind: 'outlined', icon: 'add', label: 'Add custom mode', action: 'add-custom-mode' }),
            ],
          }),
        ],
      }),
    });

    const functionalitySection = c.section({
      title: 'Functionality',
      children: c.layout({
        kind: 'stack',
        gap: 'item',
        children: [
          c.actionRow({
            icon: 'tune',
            title: 'Feature modules',
            text: 'Shopping, Expiry, Activity and Receipt scan active',
            action: 'open-modules',
          }),
          c.switchRow({
            label: 'Camera access',
            text: 'Used for barcode and receipt scanning',
            on: true,
            action: 'toggle-camera',
          }),
        ],
      }),
    });

    const dataConnectionsSection = c.section({
      title: 'Data & connections',
      children: c.layout({
        kind: 'stack',
        gap: 'item',
        children: [
          c.actionRow({
            icon: 'import_export',
            title: 'Import & export',
            text: 'Export JSON backup or restore stored items',
            action: 'open-export',
          }),
          c.actionRow({
            icon: 'people_outline',
            title: 'Sign-in providers',
            text: 'Google connected · Facebook not connected',
            action: 'open-social',
          }),
        ],
      }),
    });

    const aboutSection = c.section({
      title: 'About',
      children: c.layout({
        kind: 'stack',
        gap: 'item',
        children: [
          c.actionRow({
            icon: 'new_releases_outlined',
            title: "What's new",
            text: 'v1.12.13 · Nov 2026 release notes',
            action: 'open-changelog',
          }),
          c.actionRow({
            icon: 'description_outlined',
            title: 'Terms of service',
            text: 'Updated Oct 2026',
            action: 'open-terms',
          }),
          c.actionRow({
            icon: 'privacy_tip_outlined',
            title: 'Privacy policy',
            text: 'Updated Oct 2026',
            action: 'open-privacy',
          }),
          c.actionRow({
            icon: 'gavel',
            title: 'Open-source licenses',
            text: '42 packages · BSD-3-Clause, MIT, Apache-2.0',
            action: 'open-licenses',
          }),
          c.factList({
            facts: [
              { label: 'App version', value: '1.12.13 (39)' },
            ],
          }),
        ],
      }),
    });

    return c.adaptiveShell({
      mode: 'settings',
      modes: RAIL_MODES,
      secondaryModes: SECONDARY_MODES,
      showFab: false,
      crumbs: [
        { label: 'Dashboard', action: 'mode-dashboard' },
        { label: 'Settings' },
      ],
      title: 'Settings',
      subtitle: 'LettMat v1.12.13 · Household beta',
      actionSettings: 'open-settings',
      children: [
        accountSection,
        appearanceSection,
        modeSwitcherSection,
        functionalitySection,
        dataConnectionsSection,
        aboutSection,
      ],
    });
  },
};
