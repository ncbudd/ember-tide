# Changelog

All notable changes. The project follows [Semantic Versioning](https://semver.org/) loosely while it is 0.x: anything may change between
minor versions, and each entry says what to check when upgrading.

## Unreleased

## 0.1.63

A small update. Update the server and the phone app. The watch app has no changes of its own.

- **Up while your dog stays in bed.** With a bed radar: if you got up with your phone while a pet stayed on your side, the phone's
  last message ("on the charger by the bed") could keep you "in bed" until the phone reported again, sometimes for hours. That
  message now stops counting once the bed has read empty for 20 minutes without hearing from your phone.
- An empty side no longer shows a heart rate for a moment.
- The server address field looks like the other fields.

## 0.1.62

A small update: lying down for a few minutes no longer counts as a night. Update the server and the phone app. The watch app has no
changes of its own.

- **A few minutes in bed are not a night.** If you lie down for less than half an hour and then sleep somewhere else, the app no
  longer says good morning with "20 min in bed", asks how the temperature felt, or reviews that night. It is still listed under Sleep.
- The Simple app doesn't ask how you slept after only a few minutes in bed either.

## 0.1.61

A security fix for the phone app. Update the server and the phone app. The watch app has no changes of its own.

- **The app checks who it is talking to before it uses your home address.** If you use the `https://` address, the app falls
  back to the plain home address when the internet is down. Until now it recognized your server there by an id that anyone
  can read, so somebody else's Wi-Fi could have pretended to be your home and received your sign-in. Now the server has to
  prove that it knows your sign-in before the app sends it. This works once both the server and the app are updated and the app has
  been opened once with the `https://` address in reach.
- Two things are different with the internet down: if you are signed out, signing in waits until the `https://` address is back, and
  a home address that goes through a reverse proxy no longer works as the backup.
- Rhythm: if the connection drops while an edit is being saved, a newer edit of the same setting is no longer lost.

## 0.1.60

You can delete your own account, Tonight makes room for the buttons you need, and the night report counts more
carefully. Update the server and the phone app. The watch app has no changes of its own.

- **You can delete your own account** in Settings → Account, and your nights with it if you want.
- **In bed, or while a hot or cold flash runs, last night's cards make room** for the buttons you need on Tonight.
- **A night that starts long before your bedtime is reported from its real start.** Until now its first minutes were
  missing, and "settled in" could say 0 minutes.
- **"Too cold" or "Too warm" pressed on the morning message after midnight** counts for the night the message was about,
  not for the one that has just begun.
- A night during which the bed, the server or the phone was off no longer counts up to 10 minutes too much in bed.
- Tonight's chart: the bed's line stays inside the chart, and "in bed" is no longer crossed by the line of right now.
- In °C, Settings shows a flash's temperature and Autopilot's limits exactly as they are used, and each tap moves them
  to the next half degree.
- In Studio, questions such as "Restart the hub?" and "Add water" open on the part of the page you are looking at.
- Clearer words in Rhythm for when a phase starts, and in Sleep for times up and for which night is shown.

## 0.1.59

Temperatures in °C, and clearer words on the watch and the tablet. Update the server, the phone app and the watch app.

- **In °C, temperatures show their half degrees everywhere.** The rhythm editor and several other pages rounded 34.7 °C
  to 35 and 20.5 °C to 21, so every second tap on + seemed to do nothing. Each tap on − or + now moves the number you
  see by half a degree. What you had saved stays as it was.
- **Turning your side off on the watch right after a − or + keeps it off.** Until now the late change could turn the
  side back on.
- On the watch, a change the bed refuses says "Not now. See the app" instead of "Couldn't reach it". A side that is lent
  to a guest, or that follows the other side, is named as such.
- A side you turned on by hand no longer says "Off until wind-down" on the tablet, in the Both view and in Studio.
- Studio's Bed hub page lets you restart the hub or add water while only a guest's side is running, after asking.
- On narrow phone screens, the + buttons of an open phase in Rhythm stay inside their card.
- After a failed load, Studio's care list tries again every minute, as it says.
- A phone that somebody else signs in on no longer gets the first person's notifications, even if signing out happened
  without a connection.
- Very long notifications are shortened instead of not arriving. The server and the push relay are also ready for an
  iPhone app that is still being built; nothing changes for the phones you use now.

## 0.1.58

Two fixes from one morning: a lie-in that ended with its sleeper still in bed. Update the server. The phone and watch
apps have no changes of their own.

- **Lying in no longer ends while you are still in bed because the bed lost sight of you for a few minutes.** With a
  phone or watch that had confirmed you earlier in the night, the night could end a minute after the bed read empty.
  Now you get the same time as everyone else: your side turns off after 3 minutes out of bed (or the number you set),
  and the night goes on if you are back within 15 minutes after that. When you do get up, the night report therefore
  comes about 18 minutes later instead of almost at once.
- If you use a bed radar and it still sees you while the bed reads empty, your side stays on for up to 30 minutes.
- A pet that takes your warm spot after you get up still ends the lie-in, after about 10 minutes at most.
- "Settled in" no longer says 0 minutes when you put your phone on its charger by the bed later than that.

## 0.1.57

Your nights can now go to Health Connect on Android, and five fixes. Update the server and the phone app. The watch app
has no changes of its own.

- **Ember & Tide can write your nights to Health Connect on Android.** Sleep with stages, heart rate and breathing
  rate, each with its own switch and, where there is a choice, the source it is taken from. It is off until you turn
  it on under Settings, Watch or ring, "Write to Health Connect", and "Remove what Ember & Tide wrote" takes
  everything back out. A night that changes is replaced, never written twice, and what the app wrote is not read back
  as a watch's night. The server needs this version too.
- After "Fix this night", the Sleep tab no longer says you were asleep longer than you were in bed.
- Sleep stages from a watch, ring or the bed's maker that arrive a second time no longer overlap the first version, so
  a night's stage totals are not counted twice.
- After a single night, Sleep History shows that night's time in bed instead of "Last 1 nights … on average".
- Autopilot no longer says "1 nights", and "Start over" names the number of learning nights you actually set.
- In the app without a server, the "Tonight's plan" row in Your bed is readable on a phone again, and the practice bed
  no longer says Orion moves it.

## 0.1.56

Fixes from a full review of the app before 1.0, and one from a night a dog started. Update the server and the phone
app. The watch app has no changes of its own.

- **A large dog that sleeps like you no longer starts your night while your phone says you're up.** The bed holds off
  and asks "Is that you in bed, or <pet>?", and "It's me" starts the night at once. A start made on the dog minutes
  ago is taken back, and the timeline says so.
- **An Off command never turns a side back on.** "Off tonight" from a link, a shortcut or a typed command no longer
  turns the side back on when it is sent a second time.
- **An edit to your rhythm or schedule is no longer undone by leaving the tab.** Changing a temperature or a time and
  quickly switching tabs no longer brings back the earlier value.
- **Notifications turned off on a phone stay off.** Opening the app again no longer turns them back on.
- Turning off a side that was on by hand now also stops a hot or cold flash, so the side really goes off.
- After turning a side back on during the day, the app now says "Tonight is back on" instead of "Back on" while the
  side is still off.
- A suggestion you applied is no longer offered again one step further.
- Opening an older night from Sleep, History shows that night's review, not last night's.
- "What is this based on?" in Sleep, Review names your watch or ring only on nights it recorded something, and says
  what the bed measured itself.
- "Fix this night" and a guest stay's end time are no longer an hour off on the nights the clocks change.
- Sleep history no longer shows an average like "7 h 60".
- The wake time under tonight's chart no longer prints over the hour before it.
- A morning card that could not be put away comes back and says so. On the demo, a card you put away stays away until
  the demo resets.
- Suggestions for your bedtime and wake time no longer count "nights" of only a few minutes (a lie-down, a nap, a pet
  on the bed), which could suggest moving your wake time to the evening.
- A "Is that you in bed, or your pet?" question that has been answered no longer stays in the phone's notifications.
- When your work days go back to Monday to Friday, your rhythms are called "Weeknights" and "Weekends" again.
- A view-only account can open Settings and sign out. Before, Settings showed an error or had Sign out switched off,
  and first-time setup kept coming back.
- The Sleep tab tells a view-only account that nights are each person's own, instead of "Couldn't load your nights"
  with a "Try again" that never worked.
- "Run first-time setup again" no longer switches your temperatures between °C and °F when the phone's region uses
  the other one.
- "How did the temperature feel?" no longer says "Noted" or "Saved" for an answer that could not be saved; it asks
  again instead.

## 0.1.55

From three reports: a fan speed for each phase on a BedJet, Orion's sleep stages sooner, and a side that comes back on
when the bed lost sight of you. Update the server and the phone app. The watch app has no changes of its own.

- **BedJet: a fan speed for each phase of your rhythm.** Studio's Rhythm editor has a new Fan column: Automatic, or
  10% to 100%. "Warm at full fan, then the same temperature at 40%" is two phases with different fan speeds.
  Automatic works as before. A speed you set on the BedJet's remote is left alone until the next phase that has its
  own. Not yet run on a real BedJet by us: please tell us how the first night went.
- **Orion: the Sleep page says when Orion is still recording your night**, and picks its sleep stages up within a
  minute or two once that recording has ended.
- **Orion: end its sleep tracking with your night, if you choose.** New in Settings, Sleep data, with the
  `orion-cloud` driver, off unless you turn it on: once your night is over here and your side is empty, Orion's
  recording of it ends too. After a night that ended because the bed read empty, it waits until the side has been
  empty for 40 minutes. It uses the call the Orion app makes itself, which Orion doesn't publish and may change; if
  it is refused, the timeline says so and nothing else changes. Not yet tried on a real Orion account by us. It ends
  the recording of the Orion account the bed is connected with.
- **In bed again after the bed lost sight of you.** When your side turned off while you lay in because the bed read
  empty, it now comes back on at your wake temperature once you are seen in bed again within the hour (and stay five
  minutes). Tonight shows it as "Back in bed", with Turn off. It never does that after "I'm up", Off, or a side you
  turned off by hand.
- Studio shows its version at the bottom of the left menu, and says when an update is available.
- The phone's Rhythm tab and Studio's rhythm editor now each say that they edit the same rhythm.
- The night trace also records what a bed strip still measures while it reads a side as empty and, with
  `orion-cloud`, whether Orion itself says someone is in bed. Neither decides anything; they are there for reports
  about a bed that lost sight of a sleeper.

## 0.1.54

A simpler app: shorter Settings and Rhythm screens, and one name for each thing. Nothing was removed and your choices
are kept; the less-used ones sit one tap further in. Update the server and the phone app. The watch app has no changes
of its own.

- **Notifications: four switches instead of a long list.** Settings, Notifications now has Quiet while I sleep and
  four switches: Morning summary, Reminders and questions, Problems, Care reminders. Every single kind is still there
  under "Choose one by one".
- **The phone's Rhythm tab is shorter.** Bedtime and wake are up front. The five timing settings are under "Timing
  details", with one line that says how the night starts and when pre-conditioning begins.
- **Settings, Sleep data is shorter.** The three "after N minutes" timings are under one line, Timings.
- **One name for each thing.** The "Too hot" tap is now "Too warm" (as in the morning check-in), the phone's "More"
  tab is "Settings", and "Usually in bed" is "Bedtime". In Home Assistant the button's name changes to "Feels too
  warm"; its entity id stays the same.
- "Night screen by default" now only shows for people who have it on. The Night screen button on Tonight opens the
  night screen at any time.
- Studio no longer shows choices that cannot be used yet as greyed-out buttons; they are named in one small line.
- A link or a search result for a setting inside a folded part of Settings now opens that part and lights the row.

## 0.1.53

Fixes from two reports and from a long simulation of whole nights and mornings: off after the night, long lie-ins, and
a steadier sleep-stage estimate. Update the server and the phone app. The watch app has no changes of its own.

- **Off after the night is over is shown, and can be undone.** Off pressed once your night has ended now shows as
  "stays off tonight" with an undo. Turning your side back on brings tonight back. An "off" from Home Assistant or a
  dial on a side that is already off no longer cancels the coming night, and a repeated Off is logged once.
- **Lying in:** a long lie-in now finishes properly in Sleep. It could stay "in progress" with the time in bed cut
  short. A momentary empty reading at the end of the night no longer ends the night under someone still asleep, and a
  lie-in that is still open at noon is closed instead of running into the next night.
- **Sleep stages: the bed's own estimate is steadier.** Stages come in stretches instead of 5-minute flickers, and deep
  sleep is no longer placed in the early morning. It is still a rough guide; stages from a watch, a ring or the bed's
  maker are shown first, as before.
- **Pre-conditioning can start 15 minutes before bedtime** from the phone (it was 30, 45 or 60), and a time set in
  Studio now shows on the phone.
- After the bed restarts in the night, a sleeper whose side is read a moment after their partner's is no longer
  mistaken for a copy of the partner's side.
- A bedroom light switched off and straight back on no longer counts as lights out.
- A wake time of 12:00 noon or later is refused with a clear message instead of "phases are out of order".

## 0.1.52

Lying in that survives a short trip out of bed, clearer sleep stages, and Orion's own sleep staging fetched by itself.
Update the server and the phone app. The watch app has no changes of its own.

- **Lying in: a short trip out of bed no longer ends your night.** Your side turns off after 3 minutes out of bed and
  comes back if you are in bed again within 15 minutes. Still out after that, the night ends as before. The 3 minutes
  can be changed under Settings, Sleep data. After a lie-in, the morning summary now arrives up to 15 minutes later,
  because the night stays open in case you come back.
- **Sleep: better stage sources first.** Stages from your watch, your ring or the bed's maker are shown first, and the
  bed's own estimate only on nights with nothing better (or when you chose to trust the bed more). The estimate is
  labelled for what it is, a rough guide worked out from the bed's heart rate, breathing and movement, and can be
  turned off under Settings, Sleep data.
- **Sleep: the numbers follow Orion's own staging.** With Orion's sleep staging and no watch or ring, the time you fell
  asleep, the time to drift off and the time asleep now come from it, so they match the stages shown.
- **Orion's sleep staging arrives by itself.** It is fetched once each night is over. You no longer need to open the
  Sleep screen for it. Needs the Orion cloud connection with an API key, as before.
- The simple view says "Off while you're out of bed" instead of the next start time.

## 0.1.51

Fixes from two reports: a side that could not be turned off in the morning, a lie-in that ended by itself, and a "fell
asleep" time an hour too early. Update the server. The phone and watch apps have no changes of their own.

- **Off works after a side was turned back on by hand.** Once the night had ended and a side was turned back on (by a
  Home Assistant automation, a dial or a voice assistant), "off" from there was recorded but the side stayed on until
  noon. It now goes off right away, and the coming night stays as planned.
- **Lying in:** a bed sensor that drops out for a few seconds no longer ends the lie-in and turns the side off while you
  are still in bed. A bed that stops reporting for 5 minutes or more still ends it, as before.
- **Sleep: changing the bed yourself counts as being awake.** A change from the app, the watch, a dial or a voice
  assistant, or the bedroom light going off, means you were awake then. "Fell asleep" is no longer placed before it,
  "asleep" counts from then on, and the bed's stage estimate shows that time as awake instead of light sleep. Earlier
  nights are worked out the same way when you open them.
- Off, on, pause and flash commands from Home Assistant are listed in the night's story with where they came from.
- Updated libraries, including security fixes in urllib3.

## 0.1.50

Fixes for every kind of bed, an easier install, and screens that are easier to read. Update the server, the phone app and
the watch app.

**Beds** (each bed was checked against what its maker and the open-source projects publish today)
- **Orion:** sleep stages land on the right night, and a night that is still being recorded is read again when it is over.
  "Check the water" shows when Orion says the water is low or filling. A bed that refused both of its ids is looked up again
  instead of staying stuck until a restart.
- **Eight Sleep Pod (free-sleep):** a side in away mode runs no schedule, and that is now said plainly. A free-sleep older
  than 3.0.1 is asked to update, because it loses schedule changes.
- **BedJet:** heat stops at 40 °C (104 °F), which is all the unit does. It can be warmed again after cooling, the timer is
  set once, a unit that is off can be set up, and a BedJet V2 gets a plain message.
- **OOLER:** gets its plan before it is switched off, its clock and time zone are checked, and its clean cycle is left alone.
- **Home Assistant thermostats:** the mode is only set when it differs, so an Eight Sleep side is no longer turned on again
  at its old temperature.
- **Sleepme:** "please slow down" from Sleepme is no longer reported as "can't be reached".

**Setting up**
- **A server without a time zone** takes it from your browser at first-run setup, so bedtimes are no longer hours off after
  an install by hand. The installer asks for your zone when the machine only knows UTC.
- **New:** `sh install.sh backup` makes a consistent copy of the database and keys and prints how to put it back.
  `sh install.sh local-broker` turns on the local broker for an Orion bed and checks that it answers.
- `sh install.sh update` stops cleanly when a download fails and says when your Compose file differs from the current example
  (yours is never changed). `sh install.sh doctor` gives advice that fits your files and counts a time zone taken at
  first-run setup.
- **The install guide is half as long:** pick your machine in one table and follow one section. Remote access (HTTPS) and
  advanced setups have their own pages, and the README starts with what it is and four numbered steps.
- Home Assistant app: the setup code is only mentioned while setup is still to be done, and a wrong code says where to find
  the right one.

**App, Studio and watch**
- **Studio and Settings are easier to read:** sentence-case rows, a Rhythm editor that fits smaller screens, a tidier Nights
  explorer, a key under the Studio overview chart, and Autopilot reasons in your own degrees.
- **Watch:** the small text is larger, and with a large system font nothing is cut off or runs into the clock any more.

## 0.1.49

A small update. Update the server, the phone app and the watch app. Dials: save the shared file from Studio again and
reinstall the dial to get its two changes.

- **The "more time" button on a flash says what it does.** If you set 10 more minutes for a hot flash, the phone notification,
  the watch app and its tile now say +10 and add 10. They used to say 5 whatever you had chosen. The dial follows too.
- **Dials:** the clock page follows each person's 12 or 24-hour setting.
- **Rhythm editor:** the chart is easy to read on a phone.
- **API keys:** a very small share of new API keys (about 1 in 4,000) was always refused. They work now, with no need to make a
  new one.
- **Home Assistant:** the button "Flash +5 min" is now called "Extend flash" and adds each person's own minutes. Its entity
  id is the same, so automations keep working. There are two new sensors per side, for those minutes and for the clock setting.
- Updated libraries on the server and in the apps, including a security fix in the one the phone app is built on.

## 0.1.48

Easier to set up, and many fixes. Update the server and the phone app. The watch app gets a small update. Dials: save the
shared file from Studio again and reinstall the dial to get its fixes.

**Setting up**
- **Connect your bed in the app:** Studio, Bed hub, Bed connection. Pick your bed, paste its key or address, press Connect.
  It is tried first, and you're told in plain words what is wrong if it doesn't answer. No settings file, no restart by
  hand. A bed set with `ET_BED` still wins, so nothing changes for servers set up that way.
- **Install with one command** on a Raspberry Pi, Linux machine or Mac, or without a terminal at all through Home
  Assistant. `sh install.sh doctor` says what is wrong and how to fix it. The guide lists every password you'll need.
- **New guide:** Using Ember & Tide, and an index of all the documentation.

**Nights**
- On late nights, Deep waits as long after you get in as you set, and nights that start after 3 AM are planned from when
  you really got in. Still awake when it is due (moving about, or a bedroom light on)? It waits up to 40 minutes more.
- Hot flash and Cold flash work again when you go back to bed after your night has ended.
- Autopilot no longer cancels a change you made for the rest of the night, and its own changes aren't counted as yours.
- The morning card, morning notification, AI review and connected AI apps show the same night as Sleep.
- Nights explorer: a steady temperature is a line instead of a gap, and "Whole night" averages are right.
- Watches and rings that upload several nights at once now get every night.

**Alerts and safety**
- A second water leak on the same day, a bed that refuses changes, and overnight trouble in homes with one shared channel
  are now all reported. A guest side stays off after a leak, also after a restart.
- Removing an account, signing it out or changing its role also applies to pages that are already open, within 30 seconds.

**App and Studio**
- When something can't be saved or loaded, the app always tells you. Slow AI answers are no longer cut off.
- Easier to read on a phone: charts and tables scroll instead of shrinking, and tapping the words beside a switch flips it.
- Assistant: Undo no longer overrides something you changed since, and a double tap on Apply counts once.
- Fixes a crash with the "How does it feel?" keyboard shortcut, guest mode saying it started when it didn't, and a lost
  change when editing two rhythms quickly.
- Android: stopping a flash without a connection says so, a hidden Wi-Fi name no longer counts as being away, and "on the
  way home" is noticed sooner. The watch follows your 24-hour clock setting.
- Saving is much faster, which helps most on a Raspberry Pi.

**Home Assistant and dials**
- Home Assistant follows a change of units, phases or names right away, recovers after a dropped connection, and can turn
  your side on when you get home late. `homeassistant.local` is no longer refused on some networks.
- Dial: says when it isn't connected, and several small fixes.

## 0.1.47

Forgot password without a command, and a Home Assistant add-on. Update the server; the phone app and dials are unchanged.

- **Forgot password?** on the sign-in screen. From home, type your username and Ember & Tide writes a one-time code
  (good for 30 minutes) to its server log, the same place as the setup code. Enter it with a new password and you're
  signed in; devices still on the old password are signed out. The `reset-password` command still works.
- **Home Assistant add-on.** On Home Assistant OS (64-bit), add the repository `https://github.com/ncbudd/ember-tide`
  in the Add-on Store and install Ember & Tide: no separate computer needed. It connects to Home Assistant's API and
  MQTT broker by itself. See `addon/DOCS.md`.
- **Docs:** using the maker's app alongside Ember & Tide (turn off its schedule; Ember & Tide stays in charge).

## 0.1.46

A fix for the Orion cloud connection. Update the server; the phone app and dials are unchanged.

- **Orion topper through the cloud API key: fixes "Status offline (HTTPStatusError)"** with "400 Bad Request" in the
  logs right after setup. Orion's API now takes only the bed's device id, not its serial number, which Ember & Tide was
  sending. The device id is now used, with the serial kept as a fallback. Error statuses now include Orion's own message.

## 0.1.45

Security, reliability, and mobile app fixes. Update the server, the Android phone app, and the Wear OS app; update the
bedside dial firmware if you display temperatures in Celsius.

- **Partner privacy across every change:** changing a temperature, starting a flash, or toggling whole-bed / split mode
  now redacts the other sleeper's heart rate, breathing, presence votes, home status, and private settings just like the
  live snapshot. Saved device source credentials (Home Assistant tokens, MQTT passwords, private calendar links) are now
  sealed at rest in the database and automatically resealed on startup.
- **Tighter server and relay hardening:** stricter Home Assistant URL validation, same-host checks for grouped device
  secrets, concurrent-burst protection on sign-in rate limits, direct static file indexing for the web UI, container
  hardening in the example Compose file, Mosquitto connection/packet limits, and per-token daily quotas with
  stream-capped request reading in the push relay.
- **Post-midnight bedtimes:** schedules starting at or after midnight (`00:00`–`11:59`) now use the logical night date
  for morning summaries, alerts, and Home Assistant / dial morning check-ins instead of the next calendar day.
- **Bed drivers, engine, and Home Assistant bridge:** HTTP polling drivers (`orion-cloud`, `ha-climate`, `free-sleep`,
  `sleepme`) now mark themselves offline when polls go stale instead of recording frozen telemetry; non-occupancy drivers
  recover immediately when coming back online; Home Assistant MQTT publishing is serialized and publishes `offline` cleanly
  on shutdown; guest-mode HA/dial changes apply immediately; `mqtts://` TLS works for MQTT sensor sources; `slept_away`
  nights are excluded from Insights and Tuning Guide; bedside dials now include the `.` glyph for Celsius temperatures.
- **Phone and Wear OS apps:** WebSockets now follow the verified home-network fallback when the internet is down; bottom
  sheet close-button detection and keyboard listeners are fixed; signing out on the phone stops passive heart-rate
  monitoring on the watch; disabling all "From this phone" sources disarms background wake alarms; Wear OS now excludes
  app data from backups and device transfers.

## 0.1.44

A temperature fix. Update the server; update the bedside dial firmware to have the dials follow the new range. The phone
app is unchanged.

- **The temperature limit is now whatever your bed accepts, for both hot and cold, everywhere.** Rhythms, by-hand
  changes, Warmer and Cooler, flashes, guest sides, Autopilot, Home Assistant and the bedside dials all use the connected
  bed's own range. Before, a hidden 12–35 °C everyday cap applied, so a by-hand setting above 95 °F was shown but not
  run. Each supported bed reports its own range (Orion 10–45 °C, Sleepme 13–48 °C, Pod 55–110 °F, a bed through Home
  Assistant its thermostat's own limits). Saved rhythms are never rewritten when you switch beds; they are held to the
  bed's range when run.
- **Upgrading:** a rhythm or by-hand setting above 35 °C (95 °F) will now really run that warm, up to your bed's limit.
  The household "everyday range" settings are no longer used.
- **Bedside dials** now read their limits from Home Assistant instead of a fixed 55–110 °F, and can show Celsius.

## 0.1.43

A presence fix for two-person beds with a radar zone per side. Update the server; the phone app is unchanged.

- **An empty side no longer shows someone in bed when the person on the other side is felt through the mattress.**
  With one person in bed, the other side's pad could read "in bed" with no heartbeat of its own, or with theirs a few
  beats off, and count as occupied, so that side's night could start with nobody there. Now, when that side's radar
  zone hasn't seen anyone since its pad came on (on for 2 minutes straight, or 3 minutes in all), the pad is taken for
  an echo of the other side. It never applies once a side's night is running, so a radar losing a real sleeper in
  the night can't turn their side off. A one-reading radar flicker no longer clears this, and when the older checks
  had the two pads the wrong way round, the side its radar sees is made the real one.

## 0.1.42

A fix for turning a side on in the morning. Update the server; the phone app is unchanged.

- **Turn on in the morning works again.** After the night was over, Turn on (in the app or with a bedside dial's power
  button) was switched back off at once. It now runs until its timer or tonight's start.

## 0.1.41

Bed layouts, for a bed one person sleeps in alone. Update the server and the phone app (Settings → App version).
Homes with two people on two sides see no change.

- **Just me, the whole bed.** Settings → Bed layouts (and a new question in first-time setup, for the owner) can set
  the bed to follow one person on both sides. Getting in on either side counts, the whole bed runs your night, and
  Tonight shows one set of controls. Both bedside dials, and both sides' Home Assistant controls, adjust you.
- **Split when someone stays over.** Whole-bed homes get a Whole bed / Split switch on Tonight. Split does what Bed
  layouts says: the other side off but still recording sleep, or the other side at its own temperature. It can go
  back to Whole bed by itself once that side has been empty a while in the morning.
- **Turn the other side on for the night.** On a split night with the other side off, that side shows as off, with
  one Turn this side on button (or its dial's power button) that runs it at its own temperature until the bed goes
  back to Whole bed.
- **Side of the bed:** the "As you lie" and "From the foot of the bed" choices now sit side by side under their label.

## 0.1.40

A fix for nights started by hand before getting in. Update the server; the phone app is unchanged.

- **"Start anyway" counts from when you get in.** Starting your night by hand while your side is empty (for example
  "Start anyway" on the "you're not home" notification) now gets the side ready and holds it at the getting-in
  temperature. The night, and the app's "In bed" time, count from when you actually get in, confirmed the same way as a
  start by getting in. Getting in within 15 minutes of the button still counts from the button.

## 0.1.39

A fix for nights when one of you is away. Update the server and the phone app (Settings → App version).

- **An empty side stays empty.** When one person got into bed, the other side's pad could pick up their movement and
  show the absent person "in bed" too. If the bed radar shows that side empty for 5 minutes while the other side is
  occupied, the side is now treated as an echo, whether or not the absent person was marked away. A side whose night
  is running is never changed this way.
- **Marking yourself away in the morning covers the night.** Tapping "away" before noon, when your side never started,
  now counts from the start of last night instead of from the tap.
- **Away nights read as away.** A night with no one on your side shows "Slept away", with your watch's sleep times when
  it has them, instead of a bed summary. Time a pet spent on your side (answered as the pet) no longer counts as you.
  The "bed not started" reminder needs something to say you are home, and never fires for an echo.

## 0.1.38

A fix for getting into bed after a pet. Update the server; the phone app is unchanged.

- **"In bed" no longer waits when a pet got there first.** If a cat or dog was on your side and you then got in, the
  pet guess could hold for several minutes and show "not known yet". Now the guess is checked again as soon as your
  watch shows you have stopped walking. A phone charging (or in bedtime mode) by your side's dial counts as you being
  there, unless your watch shows you are still walking around.

## 0.1.37

A security update. Update the server; the phone app is unchanged. Local MQTT users: see the broker note below.

- **New servers ask for a one-time setup code.** Creating the owner account now needs a code the server prints in its
  log (or run `docker compose exec embertide python -m embertide setup-code`). Before, a request that only looked like
  it came from home (a tunnel, Docker Desktop, or a web page opened on a home device) could claim a new server.
  Servers that are already set up are unaffected.
- **The local broker keeps other devices away from the bed.** With the bundled broker, devices on your network can now
  only act as the bed: they can't send it commands or read heart rate and breathing. Ember & Tide uses its own port
  (1884) inside the Compose project. Older setups keep working; to switch, follow "Securing the local broker" in
  docs/install.md.
- **Stored passwords, tokens and keys are encrypted** in the database (Home Assistant, notifications, AI, cloud
  accounts, push relay), and new files in the data folder are private to the app. Back up `cloud-secret.key` together
  with the database. Going back to an older version needs the database backup from before this update.
- **Public ntfy.sh gets a private topic.** Ember & Tide generates a hard-to-guess topic and leaves out one-tap buttons
  unless you add an access token. Topics you already use keep working, with a note in Studio.
- **Sharing and sign-in.** A partner with shared control can change tonight only, not the other person's saved
  rhythm. A partner's view no longer shows the other person's watch or charger hints. Repeated wrong passwords slow
  down guessing instead of locking the owner out. Removing or demoting someone also removes their API keys. The saved
  Home Assistant MQTT password is only reused for the same broker.
- **Logs** no longer contain invite codes, webhook secrets or one-tap action codes.
- **Release and build.** Android release builds are signed only after the release is approved; the server image is
  built from exact, hash-checked dependencies and pinned base images; the push relay has tighter abuse limits.

## 0.1.36

Two phones signed in for one person. Update the server; the phone app is unchanged.

- **"Two phones are sending for you."** When you switch phones and the old one stays signed in, both send where you
  are, and an old phone with a stale location could make you look away all night. Tonight now shows a note when two
  or more phones report for you, with **Sign out** for the other phone and **Use this one** to pick the phone to listen
  to. The same list is in Settings, under Phone, watch and health. A chosen phone that goes quiet for 6 hours or signs
  out stops blocking the others.

## 0.1.35

Orion's official cloud API. Update the server; the phone app is unchanged.

- **The Orion cloud option uses Orion's official API.** Orion published an official API
  ([docs.orionsleep.com](https://docs.orionsleep.com/api)) and is retiring the older one. Make a new key at
  https://docs.orionsleep.com/api-keys (it starts with `os_`) and put it in `ET_ORION_API_KEY`. Keys from the older page
  keep working until Orion turns that API off; Studio shows "old API key: make a new one" while you use one.
- **Light brightness and quiet mode work over the cloud.** They were listed for the cloud option but only worked locally.
- **Orion's own sleep stages in the nights view.** With the cloud option, Orion's staging for your side is read from
  the new API and shown next to Ember & Tide's estimate and your watch. Checked against Orion's own totals; one
  person's night is never filed under the other.
- **Gentler with Orion's limits.** If Orion asks to slow down, every request waits as long as it says. A temperature
  Orion adjusts to fit the bed isn't sent again and again. A serial number in `ET_ORION_SERIAL` that isn't on the
  account is now an error instead of quietly using the first bed.

The local MQTT option is unchanged.

## 0.1.34

Eight Sleep Pods through Home Assistant. Update the server; the phone app is unchanged.

- **Any Eight Sleep Pod, with no changes to the Pod.** Run a Pod through the Eight Sleep integration in Home Assistant
  with `ET_BED: ha-climate`. The bed setup guide now covers three ways to connect a Pod: the Eight Sleep integration,
  free-sleep, or the Eight+ Pod 3 gateway ([docs/drivers.md](docs/drivers.md#eight-sleep-pod)). Not yet tried on a real Pod.
- **Beds in Home Assistant are set back when something else moves them.** If a bed's own schedule, Autopilot, app or
  remote changes its temperature while Ember & Tide has a side on, Ember & Tide notices within about two minutes and
  sends your temperature again. Small differences from unit conversion and rounding are left alone.
- **Whole degrees where the bed wants them.** Temperatures round to the bed's own step when it is coarser (a Pod takes
  whole degrees, also in °C).

## 0.1.33

A steadier phone app. Update the server and the phone app (Settings → App version).

- **Tonight doesn't redraw when you come back to it.** Switching back from another tab shows Tonight as you left it:
  the morning cards are already there, the chart keeps its size, Me/Both stays as you picked, and at night it opens
  straight on the night screen.
- **No false "Lost the connection".** Coming back to the app no longer flashes the banner while it reconnects; it only
  shows after the connection has really been gone for a few seconds with the app on screen.
- **Banners sit below the camera.** On phones with a camera cutout, the banner at the top is no longer hidden behind
  the status bar.
- The README has a short animated tour and lists every supported bed.

## 0.1.32

Two small Settings fixes. Update the server and the phone app (Settings → App version).

- **No watch suggestion when you already have one.** "Suggested for you" no longer asks you to add a watch or ring
  when one is already sending data.
- **The line under the Settings title shows in full** on the phone; the search bar no longer covers it.

## 0.1.31

The in-app updater now goes straight to the newest release. Update the server and the phone app (Settings → App version).

- **One update, not two.** The server used to remember the newest release from a once-a-day check, so right after a
  release the app could offer and install the previous one, and you had to update again. Opening App version and
  tapping Update now ask the server to check again first, the watch does the same, and the server's own check runs every
  6 hours instead of once a day. Apps from before this release get a fresh answer from the server on their next look.
- **Faster release images.** The web app in the Docker image is built natively on every platform, so arm64 images
  publish in minutes.

## 0.1.30

One Settings page, search that understands you, and a polish pass across the app. Update the server and the phone app
(the app updates itself from Settings → App version).

- **One Settings page.** The phone's Settings and Studio's Your settings, Notifications and People & access are now one
  page, the same on the phone and in Studio, in seven groups: You, Your nights, Notifications, Phone watch and health,
  Home, People and access, and App. Studio's sidebar has a single Settings entry; old links open the right section.
- **Search that understands you.** Suggestions as you type, other words ("dog" finds Pets, "too hot" finds Hot flash),
  typos ("Did you mean notifications?"), related settings, and settings on other pages. Picking one jumps straight to it.
- **Links straight to the setting.** Tonight's menu, the Rhythm screen, the Rhythm editor, the Sleep tab, the bed hub
  banner and the Autopilot page now open the exact setting they mention.
- **Suggested for you.** A card offers recommended settings you haven't turned on (problem alerts, quiet hours,
  Autopilot suggestions), one tap to fix or "Not now".
- **Notifications** are grouped into "About your nights" and "Problems and reminders"; alerts only the owner can act on
  show only to owners. Autopilot's limits (including the gap between changes) now live in Settings.
- **Water-leak shut-off in the Simple app.** The warning now shows there too, and nothing can turn a side back on until
  it's cleared.
- **Never stuck on Loading.** The Rhythm tab, the Rhythm editor, the Sleep tab and the sleep review show "Try again"
  after a failed load; the can't-reach-the-server screen has "Try again now".
- **Clearer words.** Flash buttons say "Cool down fast" and "Warm up fast"; the morning card says "Last night" after
  4 PM; "Exit night screen"; skipping first-time setup no longer says "You're all set"; plain first-connection and
  forgotten-password text in the app.
- **Easier to use.** The 24-hour clock setting is used everywhere; buttons and tabs are at least 44 px; better contrast
  on the red night screen and in the light theme; keyboard focus stays inside open sheets; reduced motion is respected.

## 0.1.29

A printable bedside stand for the dial, plus dependency updates. Updating the server is optional.

- **Halo dial stand.** Print files for a bedside stand for the Elecrow CrowPanel 2.1" dial are now in
  [`hardware/dial-stand/`](hardware/dial-stand/), with pictures, the slicer settings used and assembly steps.
- **Dependency updates:** cross-spawn 7.1.2 and minimatch 11.0.10 (web build tools).

## 0.1.28

A fix for Insights, plus dependency updates. Update the server.

- **Insights and Ask work again after a "how rested" check-in.** Answering only "How rested do you feel?" one morning
  (without too warm, just right or too cold) made Insights, Ask and the assistant fail for that person from then on.
  Now only mornings with a warm or cold answer count toward the temperature tips.
- **Dependency updates:** react-router-dom 7.18.6, glob 14.0.7, the UnifiedPush connector 3.3.6, Gradle 8.14.8, and
  newer pinned GitHub Actions.

## 0.1.27

Your side notices when you're away. Update the server; the phone app's new switch comes with this version too.

- **Away from home Wi-Fi means away.** When your phone has been off your home Wi-Fi for 30 minutes and nothing else
  says you're home (phone location, a Home Assistant tracker, a bedside dial), your side waits at pre-cool time and
  asks you (Wait an hour, Off tonight, Start anyway) instead of cooling an empty bed. Getting into bed still starts the
  night. Turn it off under Settings → "Off the home Wi-Fi means away".
- **Settings search.** When nothing matches, the pointer to Studio shows once instead of twice.

## 0.1.26

Two more beds, a fix for mornings after the alarm, settings search, less battery use, and fixes to how a night starts
and ends. Update the server, the phone app and the watch app.

- **Sleepme Dock Pro (new, not yet tried on a real unit).** `ET_BED=sleepme` runs the night on a Dock Pro through
  Sleepme's official cloud API with your developer token. It finds your docks by itself, stays inside Sleepme's request
  limit, and tells you when the water is low. Setup is in docs/drivers.md.
- **Eight Sleep Pod with free-sleep (new, not yet tried on a real unit).** `ET_BED=free-sleep` runs the night on a Pod
  that runs the community free-sleep software, fully on your own network. Setup is in docs/drivers.md, along with how to
  use an OOLER through Home Assistant.
- **Bed connection card in Studio.** The Bed hub shows which bed Ember & Tide is using and whether it answers, and for
  each supported bed the exact lines to put in your `.env`, with a Copy button.
- **Less battery and fewer calls.** The phone app and Studio stop checking the server while you aren't looking at them,
  and back off when the live connection drops. The watch shares one fetch between the app, tile and complication, and
  checks less often when no night is running. The phone skips location on your home Wi-Fi and doesn't look for the dial
  while you're away.
- **Getting up after your alarm ends the night.** Once the alarm the wake follows has rung, snoozes and backup alarms
  no longer move the wake later. Before, a backup alarm could put the side back into its night phases, so getting up
  was read as a trip to the bathroom and the side kept running. Staying in bed still keeps it warm until you get up.
  Setting a new alarm after you got up and lying back down still warms the bed again.
- **Early events move the wake.** When your calendar has an event early tomorrow morning, the warm wake now moves to
  45 minutes before it on its own (before, there was only a button on Tonight). It only ever moves earlier, an earlier
  alarm wins, and it goes back if the event is cancelled. Turn it off under Settings → "Wake earlier for early events".
- **Search in Settings.** Type a word at the top of Settings to see just the settings that match. The sections also
  sit under six headings now: You, Your nights, Notifications, Watch, ring and pets, Your home, and App.
- **Night fixes.** "Start now" really starts after a pause or after you got up. "Off tonight" pressed after "I'm up"
  applies to the coming night. A night you switched off partway still ends at its end time, so the morning summary goes
  out. The empty-bed cutoff no longer stops the evening's pre-cool. Changing the temperature right after "Off tonight"
  turns that side back on. The morning away check reads away periods that already ended.
- **Security.** A partner or view-only account can no longer read the other person's morning summary or AI review.
  After you swap sides, your history shows only your own readings. Sign-in and password changes are throttled more
  carefully, exports and stage imports are limited to 400 days, and a few owner-only settings check addresses more
  strictly.

## 0.1.25

Sleep stage minutes from WHOOP and Garmin. Update the server; the phone and watch apps need no update for this one.

- **WHOOP and Garmin sleep stages on the Sleep screen.** Both share how many minutes you spent in deep, light and REM
  sleep and awake each night, but not when each stage happened. Those totals now show in the week chart, in Sleep
  stages (pick WHOOP or Garmin next to the bed's own estimate) and as a 14-night chart in History. There's no timeline
  for them, because neither service provides one. Thanks to @maulikl, who built the WHOOP part (#107).
- **WHOOP naps and sleep efficiency.** Naps from WHOOP show on their day, with whether they were on the bed or away, as
  Oura and Garmin naps do. Nights WHOOP hasn't finished scoring are picked up on a later sync. After updating, a
  connected WHOOP account fetches its last 120 days once, so earlier nights get their stage minutes too.
- **Contributing.** Pull requests and issues now ask whether an AI tool helped, and which one; the README says how the
  project itself is built.

## 0.1.24

BedJet support, for testing. Update the server; the phone apps need no update for this one.

- **BedJet and other beds through Home Assistant (new, not yet tried on a real unit).** A new bed option,
  `ET_BED=ha-climate`, runs the night on a bed that Home Assistant shows as a thermostat, one per side. First up is
  the BedJet 3: warm phases heat to the planned temperature, cool phases run its fan (a faster fan for a cooler
  setting), and when its heat switches off by itself, Ember & Tide turns it back on. It's all local, over Bluetooth
  through Home Assistant. Setup is in docs/drivers.md. If you try it, please tell us how it goes.
- **Your bedside dial can be the BedJet's Bluetooth bridge.** An optional add-on file for the dial connects it to a
  BedJet 3 next to it, so you don't need another board. The dial setup in Studio offers it.

## 0.1.23

A small follow-up. Update the server; the apps need no changes for this one.

- **Catching up after a gap counts calendar days.** When a cloud account (Oura, Garmin and the others) missed a few
  nights, the catch-up could fetch one night too few if the gap was a little under a whole number of days. It now
  counts the nights on the calendar.

## 0.1.22

Garmin connects directly, cloud accounts catch up after a gap, and "Not now" works from the notification. Update the
server and the phone app: the Garmin card is new in both.

- **Garmin connects directly.** Each person pastes their own Garmin key (Settings → Watch or ring) and their sleep,
  heart rate and HRV arrive after waking, then every hour. Nothing for the owner to set up. The key is stored
  encrypted on your server. You can say how long the key lasts to get a reminder a week before it runs out, or skip
  that. Thanks to @kevinklaes for this one.
- **Cloud accounts catch up after a gap.** After a key ran out or the server was off for a few days, the next look
  fetches every night you missed (up to two weeks), not just the last two.
- **"Not now" works from the notification.** On the morning and review notifications it showed "Couldn't reach
  Ember & Tide" and the card stayed. It now puts the card away.
- **Someone else's cloud account isn't shown as yours.** With sign-in on, viewing Settings as another person now says
  they connect their own account, instead of showing (and changing) yours.

## 0.1.21

The night review opens on the night that just ended. Update the server; the apps need no changes for this one.

- **Last night is ready as soon as you're up.** When the alarm or getting up ends the night early, Sleep → Review now
  shows that night right away. Before, it kept showing the night before until the rhythm's scheduled end time, even
  though the review notification had already arrived.

## 0.1.20

The night review reads your night correctly. Update the server; the apps need no changes for this one.

- **Your own changes read the right way round.** Turning the dial down now reads as cooler in the review, with the
  amount, what the plan had, and what you used, in your units. Before, it could describe a turn down as a turn up.
- **Everything in your units, clock and order.** Autopilot's notes, signals, skin temperature and how closely the bed
  followed the plan are in your units; times use your clock; events are in order, with your phase names.
- **A "just right" morning stays just right.** A check-in or tap that says the temperature was right no longer makes
  the review suggest changes.

## 0.1.19

The review listens to your morning check-in, and check-ins now count toward suggestions. Update the server; the apps
need no changes for this one (the watch can update itself from its Settings page).

- **The night's review follows your check-in.** If you check in after the review was written, or change your answer,
  the review is rewritten with it. There's no second notification; Sleep, Review and Tonight's card show the new text.
- **Morning check-ins count toward suggestions.** Saying "Too cold" or "Too warm" on 3 of the last 7 mornings suggests
  warming the coolest step (or cooling the warmest) among the ones you were in bed for, worded as your mornings.
- Maintenance: the release build retries when the Android package servers refuse downloads.

## 0.1.18

The watch can now update itself, and the morning check-in tidies up after itself. Update the server and both apps; the
watch app needs this one installed the usual way, and updates itself from then on.

- **The watch app updates itself.** When a new version is out, the watch's Settings page shows "Update to …". It
  downloads the watch app from the release, checks it is the real, newer Ember & Tide, and the watch asks you to confirm.
  The first time, allow Ember & Tide to install apps when the watch asks.
- **Choosing how the night felt puts the "Last night" card away,** whether you answer on Tonight or from the morning
  notification. You can still change it under Sleep, Review.
- Maintenance: dependency updates (Capacitor, Vite, Firebase, Gradle). A new Python for the Docker image is now a
  deliberate change rather than an automatic update.

## 0.1.17

Clearer mornings: the morning notification, Tonight and Sleep now work together. Update the server and the phone app
together: the new notification buttons and screens need both.

- **Morning check-in in the notification.** The morning notification has Too cold / Just right / Too warm every morning.
  When suggestions are waiting it says how many, with See suggestions (opens Sleep, Review) and Not now.
- **Tapping "Your night, reviewed" opens the review.** A review that finishes soon after an unanswered morning
  notification is added to it quietly instead of sending a second one.
- **"This morning" on Tonight.** Last night at a glance with a one-tap check-in, the night's review (shown straight away
  while it's being written), and tonight's suggestions with Apply / Not now. Swipe a card away when you're done; it stays
  gone on your other devices too.
- **Sleep has Review and History.** Review shows the night's review and what it's based on, lets you change how the night
  felt, and lists tonight's suggestions (Apply, Not now, Don't suggest this). Anything you applied can be undone there for
  a week. History lists your last 30 nights with their check-ins and reviews; tap one to open it.
- **A screen that needs a newer server no longer stays blank.** Unknown API addresses now answer "not found" instead of
  the web page, so after an app update the screen shows its usual "couldn't load" message until the server is updated.
- **The dial shows "Guest" in guest mode** instead of the usual sleeper's name. Re-install the dial firmware from Studio,
  Devices, Dials to get it.

## 0.1.16

Fixes from a walkthrough of every page with real data, and from a night with a dog on the bed.

- **Nights away stay out of insights.** Insights, the tuning guide and Ask now leave out nights while you were marked away,
  like the Sleep screen already did, so a pet on your side no longer turns into advice for you. While you're away they say so.
- **Steadier insight suggestions.** "Settling takes…" uses your typical night and only shows while it's still true lately,
  "too warm/too cold" says how many mornings, and a change goes to the rhythm (weeknights or weekends) those nights belong to.
- **Insights you don't want can be put away.** Every card on Insights & Ask has "Not now", and the Ask panel can be hidden;
  both are remembered for you on every device.
- **No "hasn't sent anything" card for a watch you replaced.** If one source of watch or ring readings stops but another
  still sends (for example after moving from Health Sync to Health Connect), Insights no longer says it has gone quiet.
- **Lying in lasts while you're in bed.** After your wake time your side keeps its warm wake going until you get up,
  instead of turning off 45 minutes later while you're still asleep. A 4-hour limit stays as a safety net.
- **Watch or ring shows what is actually sending.** Instead of "None picked", Studio and phone Settings list each watch or
  ring source that reports and when it was last seen (or that it went quiet).
- **Check for an app update from the phone.** Settings, App version now has Check now: the server looks for a new
  release straight away instead of waiting for its daily check.
- **Sleep and Tonight read right.** The night's moments are in order ("Got into bed" before "In bed early"), the Nights
  explorer shows the same moments and only that night's pet questions, Tonight says where a moved wake time comes from
  ("· from your alarm"), and the week bars match the night summary.
- **Studio tidy-ups.** Overview says "Away · side stays off" for someone marked away; a short note explains when a rhythm
  phase goes past Autopilot's Never below / Never above; Autopilot opens on last night; every away night appears in
  "Nights that didn't count"; the rhythm editor's chart covers every phase temperature.
- **Clearer wording in a few places.** The asleep-time tip credits your watch or ring when stages come from it, the
  small-changes tip follows °C or °F, phone sharing labels include watch heart rate and steps, broker errors use plain
  words, and Help matches the current control names.

## 0.1.15

Update the server and the phone app together: the new Steps switch and the "Is that you in bed?" question need both.

- **Asks whether it's you or your pet when the signs disagree.** When someone gets on your side of the bed while your watch
  says it isn't you or your phone counts you walking around (using the new **Steps** switch in From this phone), a
  high-priority notification asks right away so you can tap who's there. Saying it's your pet keeps that side out of
  your night until it's empty and undoes a false start.
- **Resume when your night is on hold.** If your side turned off because the bed saw nobody there for a while (or lost
  a pet lying on it), Tonight now shows Resume, which picks your night back up. Before, "Turn on" was accepted and
  cancelled straight away.
- **Your side stays ready for bed after a false start.** If a pet (or a short lie-down) starts your night and the side
  then empties, it now keeps the getting-in temperature until you get in, instead of turning off after 30 minutes.
  A night that's really under way still turns off when you're up for a while.
- **A phone picked up from the bedside stops vouching for you.** One scan of your side's dial no longer counts as you
  being in bed for the next 20 minutes once the phone has been picked up and used since.
- **Got into bed and got up from the bed when the watch can't know.** A watch night that starts the moment it saw sleep
  (or ends the moment you woke) no longer sets the night's in-bed or got-up time: the bed's is used, so the Sleep summary
  doesn't show a false "0 min to drift off" or start the night late.
- **"Night screen by default" applies right away.** Turning it on or off now changes Tonight straight away, even if
  the screen was already open; before, it could need a trip away and back. A night screen you opened yourself stays open.

## 0.1.14

- **The Sleep summary follows "Which to trust more".** When you lean on your watch (the default), the night's story uses
  the watch's times: got into bed, fell asleep, woke and got up, the time in bed worked out from them, and "asleep" from
  the watch's stages. It used to mix the bed's times with the watch's, so the numbers didn't add up. Trusting the bed
  keeps the bed's numbers.
- **The demo's sample nights follow the plan.** The public demo's past week showed the bed several degrees off its plan
  and suggested "the bed lags behind the plan"; that came from how the demo builds its nights, not from the controller.
- **Studio says when something fails.** People & access buttons (reset password, cancel invite, revoke) show an error
  if they fail, and a list that couldn't load says so. Bed hub and Care say they couldn't load instead of Loading… forever.
- **Each watch or ring is named once** in the Sleep page's "Readings from …".
- **Setup fixes.** "Run first-time setup again" works even right after finishing setup, and says so if it fails.
  Skipping setup keeps your region's temperature unit, as the last screen showed.
- **Small app fixes.** Last night's review shows its suggestion in your units and with the phase's name (it showed °C
  and an id like `fall_asleep`). Ending your partner's night says their side is off, not yours. The Sleep page says so
  when a night can't be loaded instead of showing Loading… forever. Warmer/Cooler before Turn on stays within what the
  bed accepts. Studio's simulator and live signals use your own units. Ending guest mode from Settings shows an error
  if it fails. The Help text for Warmer/Cooler points at the right place.
- **Setup and Help layout fixes.** In setup, the "More below" pill no longer covers the work-day buttons: it shows only
  when a good part of the step is hidden, and goes away once you scroll. On a phone, a link to a Studio section (Help,
  Updates) no longer leaves the heading under the tab row.

## 0.1.13

**Upgrade note:** install this Android app version by hand one last time (from the release, as before). From then on the app
can update itself from Settings, App version.

- **Update check and in-app update.** The server checks once a day for a new release (one plain request to GitHub; turn it
  off in Studio, Help, or with `ET_UPDATE_CHECK=off`), and Studio tells the owner when one is out. The Android app can update
  itself from Settings, App version: it downloads the new APK from the release, checks its checksum and that it's signed with
  the same key and newer, then hands it to Android's installer. Each release now includes a `latest.json` manifest.
- **Hearing about updates.** The testing guide and the Android guide explain how to get an email for each release
  and how to let Obtainium install new Android app versions from the GitHub releases.

## 0.1.12

**Upgrade note:** the half-degree °F option is gone; anyone who used it sees whole degrees, and a target saved at a half degree shows rounded.

- **Easier first connection in the Android app.** The server address can be typed as it is, for example `192.168.1.20:8790`:
  for a home address the app tries `https://`, then plain `http://`, then port 8790 if the port was left out. The field
  no longer starts with `https://`, which a plain home server doesn't answer.
- **Setup is easier to find on a computer.** Studio shows a "Finish setting up your side" banner with a Start setup
  button until the short setup is done. The welcome card on a computer no longer repeats the text beside it.
- **For testers.** A beta tester feedback form and a link to Discussions for questions; install guide fixes (the broker
  on Portainer, Unraid, TrueNAS and CasaOS, Tailscale Serve with Docker, a live backup with nothing extra installed,
  the cloud option without Docker, the Home Assistant line).
- **Nights start again in the demo and the fast Simulator.** The radar settle check needed eight readings over
  seven minutes, which a demo night (one reading every five minutes) or the Simulator at ×300 could never give,
  so those nights stayed "waiting" with a flat chart and a false pet question. The check now scales to how often
  readings arrive; real nights (one reading a second) are unchanged.
- **Removed the half-degree °F setting.** °F is now always whole degrees, and each step is 1 °F (°C is unchanged,
  in 0.5 °C steps). The "Temperature steps" choice is gone from Settings and Studio, and Home Assistant shows
  1 °F steps. A saved half-degree choice is ignored, and an older app that still sends it keeps working.

## 0.1.11

**Upgrade note:** rhythm and phase names are now limited to 80 characters, with up to 12 rhythms per person.

- **Try it in your browser.** A public demo with a simulated bed is linked from the README; nothing there controls a
  real bed and changes reset every hour.
- **Demo mode hardened for public hosting.** Small requests only, a per-visitor change limit, a cap on live
  connections, an early reset if the database grows, no trace files or API docs pages, and app error reports are
  neither stored nor shown. The example demo Compose file adds memory, CPU and process limits.
- **Fixes.** Feedback dates must be real dates.

## 0.1.10

- **Leak sensor emergency off.** If a leak sensor reports water, both sides switch off and stay off until someone
  clears the alert. Filling, priming, the pump and turning on are refused meanwhile, a banner says what happened, and
  owners are told at once.
- **Demo mode.** `ET_DEMO=on` runs a self-contained demo with a simulated bed and household: no network calls, only
  safe changes allowed, and a fresh start every hour. See `docs/demo.md` and `docker-compose.demo.yml`.
- **Half-degree steps in °F.** Each person can choose ½° steps in Fahrenheit (Settings, your preferences). Whole
  degrees stay the default; the app and notifications show the same value.
- **Screens.** The night screen fits short phones, and the Studio menu scrolls on short tablets.
- **Fixes.** Hub faults keep the hub's own description.

## 0.1.9

**Upgrade notes:** behind Cloudflare (tunnel or proxy) with `ET_TRUST_PROXY=on`, add `ET_PROXY_CLOUDFLARE=on` to keep
using Cloudflare's visitor address. With `ET_AUTH_HEADER`, `ET_TRUSTED_PROXIES` must now name your proxy. A calendar
link that redirects now asks for the final link. Rhythm and phase ids are limited to letters, digits, `-` and `_`.

- **Phone notifications with no setup.** The Android app (Google push version) now gets notifications through the
  Ember & Tide push relay when your server has no Firebase key of its own. Messages are encrypted end to end; the relay
  only forwards them. Turn it off with `ET_PUSH_RELAY=off`; Web Push, ntfy, Home Assistant and webhooks remain.
- **Safety.** A side left heating or cooling with nobody on it turns off after 2 hours (a timer you chose still runs).
  "Turn my side on" stops when your rhythm starts; flashes end when you get up or go away; every-night changes,
  suggestions and the assistant always respect your limits; an "off" press is never lost while another command is on
  its way; a lie-in past noon is no longer cut off; the bedside dial works in °C.
- **Security and privacy.** Stricter proxy and sign-in handling; viewers and sleepers no longer see the partner's live
  sensors or the AI server's address; calendar links don't follow redirects and are hidden in logs; an account with
  no side doesn't count as owning every side; the MCP lockout behind a proxy is fixed.
- **Fixes.** "Up N×" no longer double-counts a brief sensor blip; deleting a pet no longer breaks notifications;
  "in bed after 0 minutes" is respected; older nights find their events again; the Both view shows "I'm up" and turn
  on; the AI model page handles Replace and load errors; AI texts point to Studio, AI model.

## 0.1.8

**Upgrade note:** the example Compose file now keeps your data in `./data` and adds a tiny `data-init` helper that
prepares the folder before the app starts (new, empty or root-owned folders are handed to the app's user). If you copied
an earlier example, add the `data-init` service and the `depends_on` lines from the new one, or keep your own setup.

- **Easier first start.** A fresh `docker compose up -d` with the example file just works: no folder to create, no
  permissions to fix. If the data folder can't be written, the app stops with a plain message saying how to fix it.
- **Beta testing guide.** `TESTING.md`: what to try, safety notes, which connection to start with (simulator, then the
  maker's API key), known limits and how to report problems. The install guide covers running without Docker.
- **Version in Studio.** Studio, Help shows the version to include in bug reports. Release notes list the APK signing
  certificate's fingerprint.
- **Suggestions in your clock style.** The tuning guide's times follow your 12/24-hour setting.

## 0.1.7

**Upgrade notes:** the image now includes the Anthropic SDK and the MCP server package. `ET_BED` with an unknown value
now stops startup with the list of drivers instead of quietly using the simulator. In the example Compose file the
bundled Mosquitto broker moved under the `local-bed` profile (`docker compose --profile local-bed up -d`), and `TZ`
defaults to `Etc/UTC`: set your own zone.

- **Bring your own AI model.** Studio, AI model: pick a local model (Ollama, LM Studio, any OpenAI-compatible server)
  or a hosted one (Claude, OpenAI, GitHub Models, Google Gemini, OpenRouter), load its models, test and save. The key
  stays on the server. `ET_LLM_*` settings remain the defaults. See docs/ai-models.md.
- **Connect AI apps (MCP).** Studio, Connect an AI app: personal keys let Claude Desktop, Claude Code, VS Code with
  Copilot, Cursor and other MCP clients read your nights and, if allowed, make the same changes Ask can, within the
  same limits. See docs/mcp.md.
- **Your language, units and clock everywhere.** New Assistant language and 12/24-hour clock settings. The assistant,
  reviews, insights, summaries and notifications follow each person's units and clock; seasons follow your time zone
  (southern hemisphere included). New people start with their region's units.
- **More home setups.** Notifications to any webhook or an Apprise server (Gotify, Pushover, Telegram, Matrix,
  email…); sign-in through a forward-auth proxy (`ET_AUTH_HEADER`); `ET_TRUSTED_PROXIES`; MQTT over TLS (`mqtts://`);
  your own bed driver (`ET_BED=python:module:Class`, docs/drivers.md); install without Docker; `.env.example`.
- **"I'm up" ends the night.** A new button on the Tonight screen (big in the morning and during a lie-in, in the
  Tonight menu otherwise) ends the current night now: the side turns off and the morning summary counts it as done,
  even if the side was paused or switched off earlier. The dial's or watch's off press in the morning does the same
  instead of switching off the coming night. A lie-in also ends about 3 minutes after your phone and watch stop
  vouching for the bed, even if something (a pet) stays on the pad.
- **Suggestions you can act on.** Tuning-guide suggestions on Tonight now open with the full text, the nights they're
  based on and the choices right there; swipe one away for "not now". Dismissals are remembered on the server, so they
  stay dismissed on every device until the pattern changes.

## 0.1.6

**Upgrade note:** the container now runs as uid and gid 1000 instead of root. If an existing bind-mounted `data` folder
is owned by root, run `chown -R 1000:1000` on it once before updating, or add `user: "0:0"` to the Compose service to
keep the old behaviour (see docs/install.md).

- **Partner away, no false dog.** When one side's sleeper is away and that pad picks up the other sleeper's own
  heartbeat (it tracks theirs and that side's radar sees nobody), it's treated as an echo of them, not as a pet, and
  never makes the present sleeper's side look empty.
- **Lie-in.** Still in bed when the night is due to end? The wake temperature keeps running until you get up (at most
  45 minutes). A snoozed or later alarm keeps the morning going a little longer, and the phone now sends alarm
  changes right away.
- **Morning summary counts only real trips.** "Up N×" counts getting up while the night was running, not lying down
  before it started, getting up after it ended, or moments when the sensors misread an echo.
- **AI review reads the night properly.** Your phase temperatures are read as the plan you chose, the bedroom
  temperature, the season and whether the pad reached its setting are taken into account, and Autopilot's own
  findings and suggestions are summed up. With no sign of discomfort it doesn't suggest a change.
- **Morning review on Tonight.** With "Every morning" on, the review arrives as a notification ("My night, reviewed",
  its own switch) and as a "Last night's review" card you can swipe away.
- **Security.** Every pull request runs tests, type checks, Android and container builds, Semgrep, Trivy, gitleaks,
  CodeQL and dependency review; releases are scanned, signed (cosign) and published with an SBOM and build
  provenance. React Router updated to 7.18 (two moderate advisories).

## 0.1.0 (first public release)

- **The container no longer runs as root.** It runs as uid and gid 1000. If an existing bind-mounted `data` folder is owned by root, run
  `chown -R 1000:1000` on it once before updating (or add `user: "0:0"` to the Compose service to keep the old behaviour).
- **Wear OS app.** Opening Ember & Tide on the watch shows pages you swipe between (Compose for Wear OS). Page 1 fits the round screen with
  nothing to scroll: your side's state, the wind-down and in-bed times (or the next change), temperature with − and + and the crown, and
  Off tonight / Resume / Turn on now. Page 2: Hot flash (snowflake) and Cold flash (sun) with +5 min and Stop. Page 3: your partner's side,
  read-only, if the server shares it. Page 4: settings (Heart rate at night, who is signed in, version). A tile and a watch-face complication too.
- Licensed under the PolyForm Noncommercial License 1.0.0: free for personal and noncommercial use, no commercial use without permission.

The first version intended for other people's homes.

### Bed control
- Drivers for the **Orion Sleep** topper over its **local MQTT** protocol (after a local DNS record), the maker's **cloud API**, and a
  built-in **simulator** with scripted sleepers, faults and a movable clock.
- One engine owns every write: everyday range 12 to 35 °C, hard range 10 to 45 °C, per-side rate limits, an end time stored before any flash.
  Firmware, Wi-Fi and low-level pump and valve commands are refused. Verified on firmware 2.6.2.
- Bed hub page: status, water, faults, Wi-Fi signal, light colour and quiet fan, restart.

### Nights and rhythms
- Per-person rhythms of phases anchored to bedtime, in-bed time, clock time or wake, for work nights and days off.
- The night starts when the person is in bed; schedule fallback, pre-conditioning, getting up at night, pause, off tonight, start now, naps.
- Hot flash and cold flash, warmer and cooler with three scopes, a Simple screen and an optional Simple app.

### Presence and sensors
- Weighted presence vote: bed strip, mmWave radar, bed scales, phone, watch, room sensors; echo, blip and stale-clock handling;
  misbehaving devices set aside with a reason.
- Context: phone home, away or heading home, calendar feeds, lights.

### Autopilot
- Seven-night calibration week, per-person normal range, explained suggestions or small bounded automatic changes, trust per source,
  morning suggestions on a cadence, optional AI assistant through a model you choose (proposals only, undoable).
- Tuning guide for bedtime and wake drift.

### Sleep and wearables
- Night summaries, moments timeline, Nights explorer, sleep stage estimates and imported stages, comparison of bed and watch.
- Health Connect sync (Android), cloud accounts for Oura, Withings, WHOOP and Polar, generic webhooks and JSON pollers, clock-shift
  alignment, duplicate handling across devices.

### Pets, guests, away, care
- Pet detection with a question you can teach, guest mode, away mode, and care reminders for the bed.

### Notifications
- FCM (optional, your own Firebase project), UnifiedPush through ntfy, Web Push for browsers and the iPhone Home Screen app, ntfy and Home
  Assistant fallbacks; quiet hours, daily caps, morning summary, one-tap actions, three tones.

### Apps and integrations
- Web app (phone layout and Studio) served by the same container; sign-in with owner, sleeper and viewer roles, invites, API keys and limited
  device keys.
- Android app with widget, Quick Settings tile, Health Connect and phone sources; Wear OS tile. Two signed builds on the Releases page: one with
  **Google push** and one with **no Google at all** (ntfy / UnifiedPush or Web Push). Same app id and key, so either installs over the other.
- Home Assistant over MQTT discovery; ESPHome bedside dial package.
- Ready-made server image `ghcr.io/ncbudd/ember-tide` (amd64 and arm64); the Compose example pulls it. Compose example with a pinned Mosquitto and an access list, and install, bed cutover, Android, configuration and
  troubleshooting guides.

### Known limits
- The Google-push app uses the project's own Firebase project, so a server needs that project's key to send to it; other servers use the no-Google app or
  build the Google-push app with their own Firebase project. A push relay that removes this limit is planned.
- No native iPhone app yet; the Home Screen web app has no Apple Health or background location.
- Only the Orion Sleep topper is supported.
