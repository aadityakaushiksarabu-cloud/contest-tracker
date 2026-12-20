# CP Contests

An Omarchy shell bar widget that tracks upcoming competitive programming contests with category badges, live **IST** countdowns, desktop reminders, and one-click registration.

![CP Contests preview](preview.png)

## Features

- **Multi-platform (zero API keys required):**
  - **Codeforces** — official JSON API (`Div. 1`, `Div. 2`, `Div. 3`, `Div. 4`, `Div. 1+2`, `Educational`, `Global`, `ICPC`, etc.)
  - **AtCoder** — upcoming & active contest schedule (`Beginner`, `Regular`, `Grand`, `Heuristic`, with rated ranges)
  - **CodeChef** — official contest list API (`Starters`, `Cook-Off`, `Lunchtime`, `DSA`, etc.)
  - **LeetCode** — upcoming contests GraphQL API (`Weekly`, `Biweekly`)
  - **CSES** — quick-link button (`CSES ↗`) to `https://cses.fi/contests` (CSES does not publish a structured upcoming-contest timestamp API)
- **Live IST countdown** in the bar and popup (toggle between **IST**, **Local**, and **UTC** right from the header).
- **Smart bar pill:** shows the soonest short live contest (`LIVE`, ≤ 6h) or the next upcoming contest countdown so multi-week online challenges do not keep the bar stuck on `LIVE`.
- **Click-to-register:** clicking any contest card or its **Register ↗** button opens the official registration page directly in your browser (using an explicit `https://` host allowlist).
- **Registered section (30m & 5m reminders):** track contests you have registered for in a dedicated **`Registered`** tab. Click **`+ Track`** on any upcoming contest (or confirm the inline prompt after clicking **`Register ↗`**) to arm **exact 30 min and 5 min reminders** before start — even if your tag filter excludes that category. Registered cards show live `30m` / `5m` alarm status pills, auto-prune 6 hours after ending, and pin a banner at the top of `Upcoming` when starting within 24 hours.
- **Official vs External segregation:** separates site-hosted official contests (`Official` — Codeforces Rounds, Educational, Global, Hello/Good Bye, AtCoder ABC/ARC/AGC/AHC, CodeChef Starters/Cook-Off/Lunchtime/DSA, LeetCode Weekly/Biweekly) from externally hosted, online-mirror, or company-sponsored contests (`External` — ICPC mirrors, Huawei challenges, Pinely/CodeTON, sponsored AtCoder rounds, college chapters). Filter with **All / Official / External** or view both under clearly labeled sections.
- **Tag-filtered reminders:** notifies before contests start (default: `60m`, `15m`, and live start) via `omarchy-notification-send` with a clickable **Register / Open** action. Open **Tags** in the footer to alert **only** for chosen categories (e.g. only `Div. 2` or only `Beginner` — combined rounds like `Div. 1+2` match both `Div. 1` and `Div. 2`). Mute individual contests with the bell icon or toggle all alerts from the footer.
- **Theme & i18n friendly:** uses Omarchy's `PopupCard`, `WidgetButton`, `BorderSurface`, `Style` tokens, and `i18n/en.json` translation catalog.

## Controls

| Action | Behavior |
|---|---|
| Left-click bar pill | Open / close the contests popup |
| Right-click bar pill | Open the next contest's registration page |
| Middle-click bar pill | Refresh contest lists immediately |
| Click contest card / `Register ↗` | Open the official registration/contest page |
| Click bell icon on a contest | Mute / unmute reminders for that contest |
| Click `IST` / `Local` / `UTC` | Cycle display timezone |
| Click `Upcoming` / `Registered` | Switch between all upcoming contests and your registered contests (30m & 5m alerts) |
| Click `+ Track` / `✓ Registered` | Add/remove a contest from `Registered` (arms/cancels 30m & 5m reminders) |
| Click `All` / `Official` / `External` | Filter between site-hosted and external/sponsored contests |
| Click `Tags` | Open the reminder tag picker (alert only for selected tags) |
| Click `Auto` | Enable / disable periodic background refreshes |
| Click `Alerts` | Enable / disable desktop reminder notifications |
| Click `CSES ↗` | Open `https://cses.fi/contests` |

## Dependencies

- Omarchy shell (Quickshell)
- `curl` (HTTPS fetch with TLS ≥ 1.2, strict timeouts, and response-size caps)
- `xdg-open` (opening validated registration links)
- `omarchy-notification-send` (desktop reminder notifications; ships with Omarchy)

## Network & Privacy Disclosure

When enabled, this plugin makes read-only HTTPS requests to these fixed endpoints only (default: once at startup and every 30 minutes when `Auto` is on):

- `https://codeforces.com/api/contest.list?gym=false`
- `https://atcoder.jp/contests/`
- `https://www.codechef.com/api/list/contests/all?sort_by=START&sorting_order=asc&offset=0&mode=all`
- `https://leetcode.com/graphql`

No credentials, telemetry, or local data are sent anywhere. You can disable periodic background refreshes at any time from the footer **Auto** chip or via `shell.json`.

Local preferences (timezone, auto-refresh, alerts, muted contest IDs, and recently sent reminder keys) are stored in:
`~/.local/state/omarchy/settings/aaditya-contests.json`

## Installation

### From Git (once published)

```bash
omarchy plugin add https://github.com/<your-username>/omarchy-cp-contests.git --enable
```

### Local Install

Copy this folder to `~/.config/omarchy/plugins/aaditya.contests/`, then run:

```bash
omarchy plugin validate ~/.config/omarchy/plugins/aaditya.contests
omarchy bar put aaditya.contests --section right
```

## Configuration (optional)

Add options under the widget entry in `~/.config/omarchy/shell.json`:

```json
{
  "id": "aaditya.contests",
  "timezone": "IST",
  "autoRefresh": true,
  "refreshMinutes": 30,
  "remindersEnabled": true,
  "reminderLeadMinutes": [60, 15],
  "reminderTags": ["Div. 2", "Beginner"],
  "hostFilter": "all",
  "platforms": ["CF", "AC", "CC", "LC"]
}
```

## Testing & Validation

```bash
node tests/model.test.js
omarchy plugin validate .
```

The unit tests verify contest parsing for all four live APIs, category classification, IST/UTC formatting, countdown formatting, reminder deduplication/muting, URL host allowlisting, and markup neutralization for shared tooltip and notification sinks.

## Removal

```bash
omarchy plugin remove aaditya.contests
rm -f ~/.local/state/omarchy/settings/aaditya-contests.json
```

## Publishing to Omarchy Plugins

1. (Optional) If you want a GitHub-domain ID, rename the folder and `"id"` in `manifest.json` to `io.github.<your-github-username>.contests` (and update `moduleName` in `BarWidget.qml`).
2. Create a public GitHub repository (e.g. `omarchy-cp-contests`) and push this directory as the repo root (`manifest.json`, `README.md`, `LICENSE`, and `preview.png` are already at the root with no symlinks).
3. Submit your repository URL at `https://plugins.omarchy.org`.

## License

MIT — see [LICENSE](LICENSE).
