# Tabbit palette

| Name | HEX | Where it is used |
|---|---|---|
| Carrot, tile top | `#FF7A30` | App icon gradient, stop 0 at y 100 (`icon.svg`, `icon-background.svg`). This is the client-approved r0 value. |
| Carrot, tile bottom | `#EC5A12` | App icon gradient, stop 1 at y 924 (vertical, userSpaceOnUse). |
| Carrot (brand, flat) | `#F26419` | `badge.svg` (the Mascot asset in the app), `icon-flat.svg`, and any single-colour brand use. Contrast: 3.2:1 on #FFFFFF and 4.6:1 on #2A2A2A, so it passes 3:1 for graphics. |
| White | `#FFFFFF` | The mark on the app icon (`icon.svg`, `icon-foreground.svg`) and the reversed symbol (`symbol-white.svg`, optically thinned). |
| Ink | `#000000` | `symbol.svg` and `menubar.svg`. The menu bar file is a template image, so macOS tints it for light and dark menu bars. |
| Ink, UI text (optional) | `#1D1D1F` | Dark text set next to the mark, such as the wordmark in the settings header. Not used inside any logo file. |

Rules:
- Use the gradient only on the app-icon tile.
- Everywhere else, use flat `#F26419`.
- In Icon Composer, use either the background layer's gradient or Composer's own gradient toggle, not both.
