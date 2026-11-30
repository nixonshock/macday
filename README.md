# MacDay

A sidebar of views over Apple Reminders and Calendar: a four-column day board, the next five days, every task, a month calendar, one list at a time, or one tag at a time. Nothing is stored in its own database — the app is a view over EventKit, so every change lands on your iPhone too.

## Install (about 2 minutes)

Grab the latest `MacDay.zip` from [Releases](../../releases/latest), unzip, and drag **MacDay.app** to /Applications.

First launch: right-click → Open (the build is ad-hoc signed, not notarized), or

```bash
xattr -dr com.apple.quarantine "/Applications/MacDay.app"
```

Building from source instead: `./install.sh` (needs `xcode-select --install`, not full Xcode).
Click **Allow** (Full Access) for Reminders and Calendar on first launch.

Requires macOS 13 Ventura or later.

## Views

| Sidebar item | What it shows | Shortcut |
|---|---|---|
| **My day** | today's tasks (plus anything overdue) with today's events above them | ⌘1 |
| **Next 5 Days** | today → +4 as five day columns (side by side, horizontal scroll), each with its events and an add field | ⌘2 |
| **All my tasks** | the four-column board below | ⌘3 |
| **Calendar** | Month / Week / Day / Agenda — opens in **Week** (time grid), remembers your last choice | ⌘4 |
| **My Lists** | one row per Reminders list; clicking one opens the same four columns scoped to it | — |
| **Tags** | one row per `#tag` in use; clicking one opens the board scoped to that tag | — |
| **Calendars** | every calendar with a coloured checkbox, grouped by account, plus All / None | — |

⌃⌘S hides the sidebar. **My Lists** and **Tags** collapse from their disclosure arrows (remembered between launches).

**Calendars** are toggled with coloured checkboxes in the sidebar, grouped by account (iCloud, each Gmail address, subscriptions). Only *hidden* calendars are remembered, so a fresh install always shows everything. Subscribed and read-only calendars are marked.

**Month** is Apple Calendar's layout: one row per week sized to its tallest cell, an **ISO week-number column** down the left, and events/tasks drawn as coloured pills inside the day — up to three per day then "+N more". Tasks carry a checklist glyph so they read differently from appointments.

**Calendar** has a timeframe dropdown in the header — Month, Week, Day, Agenda — defaulting to Week and remembering the last pick. Week shows a 6am–11pm time grid with an all-day strip; Day is the same grid for one day; Month is the grid with per-day task/event counts plus the selected day's agenda; Agenda is a day-by-day list for the current week. ‹ › steps by the active timeframe.

## The board

| Column | What lands there | Dropping a card here sets due date to |
|---|---|---|
| Today | due today **and anything overdue** (shown in red) | today (keeps its time, if any) |
| Tomorrow | due tomorrow | tomorrow |
| Upcoming | due within the next 14 days (day after tomorrow → today+14) | the day after tomorrow |
| Someday | due more than 14 days out, or no due date | clears the date |

- **Add:** "+ Add task" next to a column title, type, Enter (stays open for the next one; Esc closes). ⌘N = Today, ⇧⌘N = Tomorrow.
- **Complete:** click the circle; completed in Reminders everywhere, including your iPhone.
- **Priority:** right-click → Priority. High / Medium / Low map onto Apple's own priority field, so they show up in Reminders as `!!` / `!` and sort first within a day. A coloured bar on the card's left edge shows it.
- **Flag:** click the flag on a card (appears on hover) or right-click → Flag. Use the **Flagged** toolbar toggle to see only flagged tasks.
- **Tags:** right-click → Edit Tags, type `work, bills`. They appear as `#chips`; click a chip to filter the board by it. Search matches tags too.
- **View menu checkboxes:** Show Reminders, Show Calendars and Flagged Only are native menu toggles.
- **Lists:** pick a list in the sidebar and the board narrows to it. New tasks land in that list; on All my tasks they go to Reminders' default list. A task typed into a tag's board carries that tag.
- **Events:** today's and tomorrow's calendar events show at the top of those columns, read-only.
- **Tag chips:** clicking a `#tag` on a card jumps to that tag's view.
- ⌘R refreshes; everything also refreshes on any Reminders/Calendar change, when the app comes to front, and at midnight.

### Tags come from Reminders

Apple Reminders has real tags (type `#work` in a reminder and it becomes a chip in its Tags list). EventKit exposes **no** tag field, so MacDay reads them from **ReminderKit** — the private framework Reminders.app itself uses — one fetch per reminder, off the main thread, cached. They are merged with MacDay's own metadata tags, so both show as chips and both work as sidebar filters.

Reading is guarded: the framework is loaded by path, the class and selector are resolved at runtime, and the method's type encoding is validated before it is called. If any of that fails on a future macOS, tag reading switches itself off and the app keeps working with metadata tags only. Hard off switch:

```bash
defaults write com.nixonshock.MacDay appleTagsEnabled -bool NO
```

Writing Apple tags is not implemented yet — adding a tag inside MacDay writes the metadata line below, which is what syncs to your iPhone today.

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

`Sources/MacDay/` — `PlannerStore.swift` (EventKit reads/writes, bucketing, sidebar queries, calendar month maths), `BoardViews.swift` (root layout, board, cards), `SidebarView.swift` (sidebar + selection model), `ListViews.swift` (Next 5 Days, All Tasks, single list, single tag), `CalendarView.swift` (month/week/day time grids + agenda), `ReminderKitTags.swift` (native Reminders tag reader), `InspectorView.swift` (details panel), `Models.swift` (priority, metadata, columns), `MacDayApp.swift`. CI builds every push on a macOS runner.
