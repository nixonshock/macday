# Day Planner

One board — Today, Tomorrow, Upcoming, Someday — fed straight from Apple Reminders and Calendar.

## Install (about 2 minutes)

1. Unzip, open Terminal, and `cd` into this folder.
2. If you've never compiled anything on this Mac: `xcode-select --install` (one time; full Xcode is not needed).
3. Run `./install.sh` (or `bash install.sh` if it says permission denied)

The script compiles the app, puts **Day Planner.app** in /Applications and opens it.
Click **Allow** (Full Access) for Reminders and Calendar on first launch.

Requires macOS 13 Ventura or later. Re-run `./install.sh` any time you change the code.

## How it behaves

| Column | What lands there | Dropping a card here sets due date to |
|---|---|---|
| Today | due today **and anything overdue** (shown in red) | today (keeps its time, if any) |
| Tomorrow | due tomorrow | tomorrow |
| Upcoming | due the day after tomorrow or later | the day after tomorrow |
| Someday | no due date | clears the date |

- **Add:** the "+ Add task" button next to a column title, type, Enter (stays open for the next one; Esc closes). ⌘N = new task in Today, ⇧⌘N = Tomorrow.
- **Complete:** click the circle; it's completed in Reminders everywhere, including your iPhone.
- **Edit:** right-click a card → Rename, Move to, Mark as Done, Delete.
- **Events:** today's and tomorrow's calendar events show at the top of those columns, read-only.
- New tasks go to your default Reminders list. The coloured dot on each card is its list colour.
- ⌘R refreshes; the board also refreshes itself on any Reminders/Calendar change, when the app comes to front, and at midnight.

## Troubleshooting

- **Board says it needs access:** System Settings → Privacy & Security → Reminders (and Calendars) → turn on Day Planner, then "Try Again".
- **No permission prompt after a rebuild:** macOS sometimes remembers the old build. Run
  `tccutil reset Reminders com.nixonshock.DayPlanner && tccutil reset Calendar com.nixonshock.DayPlanner`, then reopen the app.

## Code

`Sources/DayPlanner/` — `PlannerStore.swift` (EventKit reads/writes, bucketing), `BoardViews.swift` (UI), `Models.swift`, `DayPlannerApp.swift`. Open `Package.swift` in Xcode if you want to tinker.
