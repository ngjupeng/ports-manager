# Design brief for Ports Manager

Paste the block below into Google Stitch (or any UI design AI). Everything
outside the block is context for whoever is implementing the result.

## Implementation constraints worth knowing before you pick a design

The panel is a native macOS `NSMenu` attached to a menu bar icon. Each row can
be a fully custom `NSView`, so almost any visual design is buildable: badges,
bars, sparklines, two-tone text, icons, per-row backgrounds. What is NOT
controllable:

- **The panel background, corner radius and shadow are drawn by macOS.** The
  design cannot specify its own window chrome, blur amount or border.
- **Hover highlight is an accent-colored fill** across the full row width.
  Anything that relies on subtle grey-on-grey contrast disappears when
  highlighted. Every element needs to survive a saturated background.
- **Width is set by the widest row**, so the design must degrade gracefully
  from a 6-character name to a 30-character one.
- No animation, no scrolling within the panel, no drag and drop.

---

```
Design a dropdown panel for a macOS menu bar utility called Ports Manager.

WHAT IT IS
A developer runs 10 to 15 local web servers at once across different projects.
This panel drops down from a menu bar icon and answers three questions at a
glance: what is running, on which port, and is anything misbehaving. Clicking a
row opens a submenu with actions (open in browser, reveal in Finder, kill).

CANVAS
- A dropdown panel, not a window and not a mobile screen.
- No title bar, no traffic-light buttons, no sidebar, no tabs, no browser chrome.
- Width 320 to 520 pt. Height grows with content, roughly 8 to 20 rows.
- Design BOTH a dark and a light version. Dark is the primary.
- macOS native visual language: SF Pro, system greys, system accent colors,
  8 to 10 pt corner radii. It should look like it ships with the OS, not like
  a web dashboard.

DATA IN EACH ROW
1. Project name, 4 to 30 characters. Some contain a slash: "acme-app/web".
2. Port number, 4 to 5 digits. Some processes hold several ports and show the
   primary plus a count, e.g. "5037 +2".
3. Whether the port serves a web page. Roughly 80% do. The other 20% are
   databases and tooling that a browser can never open. This distinction must
   be obvious without reading text, because it determines whether clicking the
   row does anything useful.
4. CPU percent. Almost always 0, occasionally 30 to 90 when something runs away.
   The rare high value is the whole point; the common zero is noise.
5. Memory, 5 MB to 2 GB. Comparing sizes down the list matters more than the
   exact number.
6. Uptime, "4h 12m" to "16d 22h".

GROUPING
Two labelled groups: "Projects" (the developer's own code) and "Services"
(Postgres, Redis, Docker). Services are usually 1 to 3 rows.

SAMPLE DATA, use exactly this
  Projects
    storefront                3000   1.4%    209 MB   4h 12m   serves web
    inventory-reconciler-api   5181   0%       61 MB    8d 4h   serves web
    docs-site                 5183   32%     393 MB    1h 6m   serves web
    worker-queue              5190   3.8%    1.3 GB    3d 1h   serves web
    acme-app/mobile        5037 +2   0%       18 MB    7d 0h   no web
  Services
    postgres                  5432   0.4%     95 MB   14d 4h   no web
    redis                     6379   0%       11 MB   14d 4h   no web

PROBLEMS WITH THE CURRENT DESIGN, solve these
- It is five columns of near-identical grey text. Everything has equal weight,
  so nothing is findable.
- CPU reads "0.0%" on almost every row. Repeated zeros are pure noise and they
  bury the one row at 32%.
- Short names leave a large empty gap before the numbers; the panel reads as
  mostly dead space.
- The longest name collides with the port column.
- Memory is text only, so you cannot see at a glance that one process is using
  six times more than the others.

WHAT GOOD LOOKS LIKE
- Scanning for a specific port takes under a second.
- A runaway CPU or memory hog is visible without reading any number.
- Rows that cannot open in a browser are distinguishable at a glance.
- Idle, healthy rows recede. Only anomalies attract attention.
- Dense but not cramped. This is a utility, not a dashboard.

STATES TO SHOW
- Default panel, dark.
- Default panel, light.
- One row hovered, with an accent-colored full-width highlight behind it. Show
  that every element is still legible on that saturated background.
- Empty state: nothing is running.

DELIVER
Two or three distinct directions, not variations of one idea. For each, show
the full panel plus a zoomed detail of a single row with spacing and type sizes
labelled.
```

---

## After Stitch produces something

Bring back the image. Implementable as-is: custom row views, bars, badges,
colored text, icons, per-row backgrounds, two-tone typography, section headers.
Needs discussion: anything depending on panel-level blur, custom panel shape,
animation, or hover states more elaborate than a single accent fill.
