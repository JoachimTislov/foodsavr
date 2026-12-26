// F1: Signed-Out Landing & Sign-In — ported directly from lib/views/landing_page_view.dart
// and lib/widgets/landing/landing_feature.dart, enhanced with implicit guest sign-in.

export default {
  title: 'Landing & sign-in',
  design: 'F1',
  states: {
    landing: { label: 'Landing (implicit guest entry)', mode: 'landing', variants: ['compact-light', 'medium-light', 'expanded-light', 'medium-dark'] },
    signin: { label: 'Sign in', mode: 'signin', variants: ['compact-light', 'medium-light', 'expanded-light'] },
  },
  render({ mode, c }) {
    if (mode === 'landing') {
      const valueRows = c.layout({
        kind: 'stack',
        gap: 'item',
        children: [
          c.actionRow({
            icon: 'kitchen',
            title: 'Pantry overview',
            text: 'Know what is in your fridge and cupboards.',
            noChevron: true,
          }),
          c.actionRow({
            icon: 'hourglass_bottom',
            title: 'Expiry reminders',
            text: 'Use food before it goes bad.',
            noChevron: true,
          }),
          c.actionRow({
            icon: 'checklist',
            title: 'Smart shopping lists',
            text: 'Buy what is missing, nothing more.',
            noChevron: true,
          }),
        ],
      });

      const ctaStack = c.layout({
        kind: 'stack',
        gap: 'item',
        children: [
          c.button({ label: 'Get started', full: true, action: 'continue-guest' }),
          c.button({ kind: 'outlined', label: 'I already have an account', full: true, action: 'open-signin' }),
          c.text({ kind: 'caption', muted: true, text: 'Starts right away as a guest — create an account anytime to sync.' }),
        ],
      });

      const legal = c.layout({
        kind: 'row',
        gap: 'item',
        children: [
          c.button({ kind: 'text', label: 'Privacy Notice', action: 'open-privacy' }),
          c.button({ kind: 'text', label: 'Terms of Service', action: 'open-terms' }),
        ],
      });

      return c.adaptiveShell({
        mode: 'settings',
        modes: [],
        secondaryModes: [],
        showFab: false,
        title: 'Less waste, easier meals.',
        subtitle: 'Keep track of the food you have, see what expires soon, and shop only for what you need.',
        crumbs: [],
        children: [valueRows, ctaStack, legal],
      });
    }

    const credentials = c.section({
      surface: 'card',
      children: [
        c.factList({
          facts: [
            { label: 'Email Address', value: 'bob@example.com' },
            { label: 'Password', value: '••••••••••••' },
          ],
        }),
        c.layout({
          kind: 'spread',
          gap: 'item',
          children: [
            c.chip({ kind: 'filter', label: 'Remember me', selected: false, action: 'toggle-remember' }),
            c.button({ kind: 'text', label: 'Forgot Password?', action: 'forgot-password' }),
          ],
        }),
        c.button({ icon: 'login', label: 'Login', full: true, action: 'submit-signin' }),
        c.button({ kind: 'outlined', icon: 'g_mobiledata', label: 'Continue with Google', full: true, action: 'signin-google' }),
        c.button({ kind: 'outlined', icon: 'facebook', label: 'Continue with Facebook', full: true, action: 'signin-facebook' }),
      ],
    });

    const footer = c.layout({
      kind: 'stack',
      gap: 'tight',
      children: [
        c.layout({
          kind: 'row',
          gap: 'tight',
          children: [
            c.text({ kind: 'caption', muted: true, text: "Don't have an account?" }),
            c.button({ kind: 'text', label: 'Sign up', action: 'open-signup' }),
          ],
        }),
        c.text({ kind: 'caption', muted: true, text: 'By signing in, you agree to our Terms of Service and Privacy Policy.' }),
      ],
    });

    return c.adaptiveShell({
      mode: 'settings',
      modes: [],
      secondaryModes: [],
      showFab: false,
      title: 'Welcome back',
      subtitle: 'Sign in to LettMat to manage your inventory.',
      crumbs: [{ label: 'Back to start', action: 'back-landing' }, { label: 'Sign in' }],
      children: [credentials, footer],
    });
  },
};
