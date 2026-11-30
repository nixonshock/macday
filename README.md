# MacDay

One board — Today, Tomorrow, Upcoming, Someday — fed straight from Apple Reminders and Calendar.

## Install (about 2 minutes)

Grab the latest `MacDay.zip` from [Releases](../../releases/latest), unzip, and drag **MacDay.app** to /Applications.

First launch: right-click → Open (the build is ad-hoc signed, not notarized), or

```bash
xattr -dr com.apple.quarantine "/Applications/MacDay.app"
```

Building from source instead: `./install.sh` (needs `xcode-select --install`, not full Xcode).
Click **Allow** (Full Access) for Reminders and Calendar on first launch.

Requires macOS 13 Ventura or later.

## How it behaves

| Column | What lands there | Dropping a card here sets due date to |
|---|---|---|
| Today | due today **and anything overdue** (shown in red) | today (keeps its time, if any) |
| Tomorrow | due tomorrow | tomorrow |
| Upcoming | due the day after tomorrow or later | the day after tomorrow |
| Someday | no due date | clears the date |

- **Add:** "+ Add task" next to a column title, type, Enter (stays open for the next one; Esc closes). ⌘N = Today, ⇧⌘N = Tomorrow.
- **Complete:** click the circle; completed in Reminders everywhere, including your iPhone.
- **Priority:** right-click → Priority. High / Medium / Low map onto Apple's own priority field, so they show up in Reminders as `!!` / `!` and sort first within a day. A coloured bar on the card's left edge shows it.
- **Flag:** click the flag on a card (appears on hover) or right-click → Flag. Use the **Flagged** toolbar toggle to see only flagged tasks.
- **Tags:** right-click → Edit Tags, type `work, bills`. They appear as `#chips`; click a chip to filter the board by it. Search matches tags too.
- **Lists:** the toolbar picker filters the board to one Reminders list or All Lists. It's remembered between launches, and new tasks land in the list you're viewing.
- **Events:** today's and tomorrow's calendar events show at the top of those columns, read-only.
- ⌘R refreshes; the board also refreshes on any Reminders/Calendar change, when the app comes to front, and at midnight.

### Where flag and tags live

Apple's EventKit has no flag or tag field. Both are stored in a single marked line at the end of the reminder's notes:

```
[[macday]] flag=1 tags=work,bills
```

That means they sync through iCloud, survive a reinstall, and remain readable in the Reminders app. Your own note text is preserved untouched — the marker line is stripped before anything is displayed or edited.

## Troubleshooting

- **Board says it needs access:** System Settings → Privacy & Security → Reminders (and Calendars) → turn on MacDay, then "Try Again".
- **No permission prompt after a rebuild:** macOS sometimes remembers the old build. Run
  `tccutil reset Reminders com.nixonshock.MacDay && tccutil reset Calendar com.nixonshock.MacDay`, then reopen the app.

## Code

`Sources/MacDay/` — `PlannerStore.swift` (EventKit reads/writes, bucketing), `BoardViews.swift` (UI), `Models.swift` (priority, metadata, columns), `MacDayApp.swift`. CI builds every push on a macOS runner.
