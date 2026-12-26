---
name: "Hush — Editorial Vinyl Sleeve"
description: "Japanese audiophile vinyl sleeve and hi-res DAC playback interface built on pure matte black, warm off-white paper, razor-sharp 0px geometry, and a single vermilion red marker."
---

## Overview

Hush is an editorial vinyl sleeve and high-resolution audio playback interface inspired by Japanese audiophile pressings and physical obi-strips. The experience pairs a pure matte black vertical obi-strip along the left edge with warm off-white archival paper, giant left-aligned condensed grotesque typography, and a full-bleed square cover anchored to the right edge. A single vermilion red marker signals live playback state and active track position without visual clutter.

## Colors

The palette is strictly anchored to two physical print surfaces—pure matte black (`#0D0D0D`) for the obi-strip and primary ink, and warm off-white paper (`#F3EFE6`) for the sleeve body—punctuated by a single vermilion red (`#D9381E`) marker for active playback status and track indexing. No gradients, neon accents, or soft grays are used.

```yaml
colors:
  matte-black: "#0D0D0D"
  on-matte-black: "#F3EFE6"
  paper-white: "#F3EFE6"
  on-paper-white: "#0D0D0D"
  paper-surface-dim: "#E6E2D9"
  paper-surface-bright: "#FEFCF8"
  ink-muted: "#605E58"
  ink-on-dark-muted: "#ADABA3"
  hairline-dark: "#31302B"
  hairline-light: "#CAC6BE"
  vermilion-red: "#D9381E"
  on-vermilion-red: "#FEFCF8"
  primary: "#0D0D0D"
  on-primary: "#F3EFE6"
  secondary: "#31302B"
  on-secondary: "#F3EFE6"
  surface: "#F3EFE6"
  on-surface: "#0D0D0D"
  surface-container: "#E6E2D9"
  on-surface-variant: "#484740"
  accent: "#D9381E"
  on-accent: "#FEFCF8"
  outline: "#605E58"
  outline-variant: "#CAC6BE"
```

## Typography

A three-role editorial grotesque and technical monospace hierarchy: **Barlow Condensed** commands the giant left-aligned sleeve title and section headings, **Commissioner** handles concise liner notes and track titles, and **Reddit Mono** renders catalog numbers, DAC sample rates (`96 kHz`), timestamps, and vertical track indices with tabular precision.

```yaml
typography:
  display-xl:
    fontFamily: "Barlow Condensed"
    fontSize: 120px
    fontWeight: 700
    lineHeight: 108px
    letterSpacing: -2px
  display-xl-mobile:
    fontFamily: "Barlow Condensed"
    fontSize: 32px
    fontWeight: 700
    lineHeight: 36px
    letterSpacing: -0.5px
  display-lg:
    fontFamily: "Barlow Condensed"
    fontSize: 64px
    fontWeight: 700
    lineHeight: 64px
    letterSpacing: -1px
  display-lg-mobile:
    fontFamily: "Barlow Condensed"
    fontSize: 32px
    fontWeight: 700
    lineHeight: 36px
    letterSpacing: -0.5px
  headline-lg:
    fontFamily: "Barlow Condensed"
    fontSize: 36px
    fontWeight: 600
    lineHeight: 40px
    letterSpacing: -0.5px
  headline-lg-mobile:
    fontFamily: "Barlow Condensed"
    fontSize: 28px
    fontWeight: 600
    lineHeight: 32px
    letterSpacing: -0.25px
  headline-md:
    fontFamily: "Barlow Condensed"
    fontSize: 24px
    fontWeight: 600
    lineHeight: 28px
    letterSpacing: 0px
  title-md:
    fontFamily: "Commissioner"
    fontSize: 16px
    fontWeight: 600
    lineHeight: 24px
    letterSpacing: 0px
  body-lg:
    fontFamily: "Commissioner"
    fontSize: 16px
    fontWeight: 400
    lineHeight: 24px
    letterSpacing: 0px
  body-md:
    fontFamily: "Commissioner"
    fontSize: 14px
    fontWeight: 400
    lineHeight: 20px
    letterSpacing: 0px
  label-lg:
    fontFamily: "Reddit Mono"
    fontSize: 13px
    fontWeight: 500
    lineHeight: 18px
    letterSpacing: 0.5px
  label-md:
    fontFamily: "Reddit Mono"
    fontSize: 12px
    fontWeight: 500
    lineHeight: 16px
    letterSpacing: 0.8px
  label-sm:
    fontFamily: "Reddit Mono"
    fontSize: 12px
    fontWeight: 500
    lineHeight: 14px
    letterSpacing: 1px
```

## Layout & Spacing

The layout uses an asymmetric three-zone editorial grid: a fixed-width vertical Japanese obi-strip (`88px`) pinned to the left edge, a left-aligned typographic sleeve column with generous paper margins, and a full-bleed square cover artwork anchored flush to the right edge. All spacing follows a strict 4px/8px grid.

```yaml
spacing:
  gutter-xs: 4px
  gutter-sm: 8px
  gutter-md: 16px
  gutter-lg: 24px
  gutter-xl: 32px
  section: 48px
  page-margin: 32px
  obi-width: 88px
```

## Elevation & Depth

Flat print-sheet layering with zero drop shadows and zero blur. Hierarchy is established through stark surface polarity (matte black obi-strip against warm off-white paper), crisp 1px hairline rules, and scale contrast.

## Shapes

Razor-sharp 0px corners across every container, button, track row, badge, and cover frame—honoring die-cut cardstock and physical vinyl sleeve geometry.

```yaml
rounded:
  none: 0px
  sm: 0px
  DEFAULT: 0px
  md: 0px
  lg: 0px
  xl: 0px
  full: 0px
```

## Motion & Micro-interaction

Motion is crisp, mechanical, and restrained—like a precision tonearm cueing onto vinyl. Interactive track selections and transport toggles respond within 100ms with no decorative looping animations.

```yaml
motion:
  state-change:
    duration: 100ms
    delay: 0ms
    timingFunction: ease-out
  surface-enter:
    duration: 200ms
    delay: 0ms
    timingFunction: cubic-bezier(0.2, 0, 0, 1)
  surface-exit:
    duration: 150ms
    delay: 0ms
    timingFunction: cubic-bezier(0.3, 0, 1, 1)
```

## Voice & Content Strategy

- **Tone of voice:** Quiet, technical, archival. Liner-note brevity without marketing fluff.
- **Capitalisation:** Uppercase for catalog codes, obi-strip headers, and track indices; sentence case for liner notes and track titles.
- **Numbers & units:** Tabular monospace figures for DAC sample rates (`96 kHz / 24-BIT`), catalog numbers (`HSH-004`), and track durations (`04:18`).

## Components

Component implementations live as individual HTML sticker sheet files in
`components/`. Each file contains the canonical, styled HTML components with
`<!-- COMPONENT: name -->` comment markers. Read each file before use.

- **Badge** → `@components/badge.html` — `badge-numeric`, `badge-dot`
- **Button** → `@components/button.html` — `button-primary`, `button-icon`, `button-with-icon`
- **List** → `@components/list.html` — `list-single`, `list-two-line`, `list-leading-icon`, `list-trailing-action`, `list-interactive`, `list-interactive-2`
- **Typography** → `@components/typography.html` — `typography-display`, `typography-body`, `typography-label`
