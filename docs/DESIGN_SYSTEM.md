# Paceon design system

**Name** Paceon: "pace on". **Logo** a P whose stem is a road and whose bowl is a lap, left
open at the finish so it reads as a route in progress.

| Token | Dark | Light | Use |
|---|---|---|---|
| ground | `#0E1110` | `#F6F7F4` | screen |
| surface | `#171B19` | `#FFFFFF` | cards, sheets |
| raised | `#212724` | `#ECEFE9` | inputs, chips |
| line | `#2E3531` | `#DADFD6` | hairlines |
| ink | `#F2F5EF` | `#121614` | text |
| muted | `#9AA59E` | `#5A655E` | secondary text |
| volt | `#C8F031` | `#C8F031` | primary fill, always with `#121614` on top |
| voltInk | `#C8F031` | `#4A6100` | accent used as text or line |
| danger | `#FF6B5E` | `#C2321F` | destructive, errors |

Sport colours, always paired with an icon: run volt, ride `#4DB5FF`, walk `#FFB443`, hike `#C79BFF`.

**Type** Barlow Condensed for numbers and titles, Barlow for everything else. Both are OFL and
bundled, so they work offline.

**Space** 4, 8, 12, 16, 24, 32. Screen margin 16. **Radius** 8 controls, 14 cards, full for
the record button. Cards are separated by hairlines, not shadows.

**Touch** targets are at least 48 px; recording controls at least 72 px, for use while moving.

**Motion** 150 ms for state, 250 ms for navigation, 600 ms for count-ups. All of it is skipped
when the system asks for reduced motion. The record pulse means "recording" and nothing else.

## Charts

| Sport | Light | Dark |
|---|---|---|
| Run | `#4A6100` | `#85A21C` |
| Ride | `#0B6BB0` | `#3795DB` |
| Walk | `#945600` | `#CC8226` |
| Hike | `#7440B8` | `#A679E3` |

Both sets pass the checks for lightness, colour-blind separation and contrast on their own surface.
A colour belongs to a sport and never to a rank. One axis per chart. Text uses text colours, not
series colours. Every chart has tooltips and a table view.
