// Settings (F3): Ported directly from lib/widgets/settings/settings_section.dart,
// settings_icon.dart, and segmented_pill.dart (outside uppercase headers, flat
// 20px surfaceContainer groups, circular SettingsIcon, primary SegmentedPill),
// plus a compact 2x2 Quick Tiles suggestion. Fits cleanly on one screen.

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
  title: 'Settings (single-screen)',
  design: 'F3',
  states: {
    default: {
      label: 'Ported app SettingsSection + SegmentedPill',
      variant: 'app',
      variants: ['compact-light', 'medium-light', 'medium-dark', 'expanded-light'],
    },
    'suggestion-compact-tiles': {
      label: 'Suggestion · 2×2 Quick tiles + inline bar',
      variant: 'tiles',
      variants: ['compact-light', 'medium-light', 'expanded-light'],
    },
  },
  render({ variant, c }) {
    if (variant === 'tiles') {
      const tileGrid = c.layout({
        kind: 'grid',
        cols: { compact: 2, medium: 2, expanded: 4 },
        children: [
          c.actionRow({
            variant: 'tile',
            icon: 'person_outline',
            title: 'Account',
            text: 'Joachim · Google',
            action: 'open-account',
          }),
          c.actionRow({
            variant: 'tile',
            icon: 'tune',
            title: 'Features & modes',
            text: 'Modules · Switcher',
            action: 'open-mode-switcher',
          }),
          c.actionRow({
            variant: 'tile',
            icon: 'import_export',
            title: 'Backup & export',
            text: 'JSON export · Restore',
            action: 'open-export',
          }),
          c.actionRow({
            variant: 'tile',
            icon: 'info_outline',
            title: 'About & legal',
            text: 'Licenses · v1.12.13',
            action: 'open-licenses',
          }),
        ],
      });

      const appearanceBar = c.section({
        title: 'Appearance',
        surface: 'group',
        children: c.layout({
          kind: 'spread',
          gap: 'item',
          children: [
            c.segmented({
              ariaLabel: 'Theme mode',
              options: [
                { icon: 'brightness_auto', ariaLabel: 'System theme', selected: true, action: 'theme-system' },
                { icon: 'light_mode', ariaLabel: 'Light theme', action: 'theme-light' },
                { icon: 'dark_mode', ariaLabel: 'Dark theme', action: 'theme-dark' },
              ],
            }),
            c.segmented({
              ariaLabel: 'App language',
              options: [
                { label: 'EN', selected: true, action: 'lang-en' },
                { label: 'NB', action: 'lang-nb' },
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
        omitTitle: true,
        crumbs: [
          { label: 'Dashboard', action: 'mode-dashboard' },
          { label: 'Settings' },
        ],
        title: 'Settings',
        actionSettings: 'open-settings',
        children: [tileGrid, appearanceBar],
      });
    }

    // Default: Ported FoodSavr SettingsSection + circular SettingsIcon + SegmentedPill
    const generalSection = c.section({
      title: 'General',
      surface: 'group',
      flush: true,
      children: c.list({
        divided: true,
        items: [
          c.actionRow({
            variant: 'settings',
            icon: 'person_outline',
            title: 'Account & sign-in',
            text: 'Joachim · Google connected · Delete account',
            action: 'open-account',
          }),
          c.actionRow({
            variant: 'settings',
            icon: 'tune',
            title: 'Features & modes',
            text: 'Feature modules · Mode switcher · Camera',
            action: 'open-mode-switcher',
          }),
          c.actionRow({
            variant: 'settings',
            icon: 'import_export',
            title: 'Import & export',
            text: 'Export JSON backup or restore stored items',
            action: 'open-export',
          }),
          c.actionRow({
            variant: 'settings',
            icon: 'info_outline',
            title: 'About & legal',
            text: "What's new · Terms · Privacy · Licenses · v1.12.13",
            action: 'open-licenses',
          }),
        ],
      }),
    });

    const appearanceSection = c.section({
      title: 'Appearance',
      surface: 'group',
      children: c.layout({
        kind: 'stack',
        gap: 'item',
        children: [
          c.layout({
            kind: 'spread',
            gap: 'item',
            children: [
              c.text({ kind: 'subtitle', text: 'Theme' }),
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
              c.text({ kind: 'subtitle', text: 'Language' }),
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

    return c.adaptiveShell({
      mode: 'settings',
      modes: RAIL_MODES,
      secondaryModes: SECONDARY_MODES,
      showFab: false,
      omitTitle: true,
      crumbs: [
        { label: 'Dashboard', action: 'mode-dashboard' },
        { label: 'Settings' },
      ],
      title: 'Settings',
      actionSettings: 'open-settings',
      children: [generalSection, appearanceSection],
    });
  },
};
