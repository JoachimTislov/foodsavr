# Designs

One folder per app version (`pubspec.yaml`), split by the window size each view is drawn at. Each view holds its render (`screen.png`) and, when exported, its Stitch source (`code.html`). `_dark` marks a dark theme variant.

| Folder | Window size (`lib/constants/adaptive_layout.dart`) |
| --- | --- |
| `mobile/` | Compact, below 600 |
| `desktop/` | Expanded, from 840 |

Medium (600-839) has no designs yet; add `tablet/` with the first one. Colors, type and radii come from `lib/utils/app_theme.dart`, which is canonical.

[1.2.0/ux-layout-suggestions.md](1.2.0/ux-layout-suggestions.md) holds draft UX and layout suggestions for this version. They are not spec.

[next/](next/README.md) holds modular drafts of future designs. They are not spec.
