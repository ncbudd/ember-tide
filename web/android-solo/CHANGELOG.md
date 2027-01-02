# Ember & Tide Solo

Versions of the phone app that works without a server (tags `solo-v…`). The server and the normal app have their own
[CHANGELOG](../../CHANGELOG.md).

## 0.1.13

Still **experimental**: tested on simulated beds only so far. Keep your bed's own app or remote at hand. Coming from 0.1.12? The update
comes in the app. This version brings Solo level with version 0.1.63 of the server and the normal app.

- An empty side no longer shows a heart rate for a moment.
- The other fixes in 0.1.63 are about a bed radar and the server's address, which Solo doesn't have.

## 0.1.12

Still **experimental**: tested on simulated beds only so far. Keep your bed's own app or remote at hand. Coming from 0.1.11? The update
comes in the app. This version brings Solo level with version 0.1.62 of the server and the normal app.

- **A few minutes in bed are not a night.** If you lie down for less than half an hour and then sleep somewhere else, the app no
  longer says good morning with "20 min in bed" or asks how you slept. The night is still listed under Sleep.
- **From the practice bed to your own.** Your bed gets the plans for the coming nights right away, instead of up to a minute later.

## 0.1.11

Still **experimental**: tested on simulated beds only so far. Keep your bed's own app or remote at hand. Coming from 0.1.10? The update
comes in the app. This version brings Solo level with version 0.1.61 of the server and the normal app.

- **Nothing you need to hurry for.** The security fix in 0.1.61 is about reaching a server over the internet, which Solo doesn't do.
- Rhythm: an edit is no longer lost if the one before it was saved without an answer.

## 0.1.10

Still **experimental**: tested on simulated beds only so far. Keep your bed's own app or remote at hand. Coming from 0.1.9? The update
comes in the app. This version brings Solo level with version 0.1.60 of the server and the normal app.

- **A night that starts long before your bedtime is reported from its real start.** Until now its first minutes were missing, and
  "settled in" could say 0 minutes.
- A night during which the bed or the phone was off no longer counts up to 10 minutes too much in bed.
- Tonight's chart: the bed's line stays inside the chart, and "in bed" is no longer crossed by the line of right now.
- In °C, Settings shows a flash's temperature and Autopilot's limits exactly as they are used, and each tap moves them to the next
  half degree.
- Clearer words in Rhythm for when a phase starts, and in Sleep for times up and for which night is shown.

## 0.1.9

Still **experimental**: tested on simulated beds only so far. Keep your bed's own app or remote at hand. Coming from 0.1.8? The update
comes in the app. This version brings Solo level with version 0.1.59 of the server and the normal app, and adds one thing to it.

- **In °C, temperatures show their half degrees everywhere.** The rhythm editor and several other pages rounded 34.7 °C to 35 and
  20.5 °C to 21, so every second tap on + seemed to do nothing. Each tap on − or + now moves the number you see by half a degree.
  What you had saved stays as it was.
- **Last night's cards make room** once you are in bed for the night, and while a hot or cold flash runs, so that Stop is right under
  the temperature. They come back afterwards.
- On narrow phone screens, the + buttons of an open phase in Rhythm stay inside their card.

## 0.1.8

Still **experimental**: tested on simulated beds only so far. Keep your bed's own app or remote at hand. Coming from 0.1.7? The update
comes in the app. This version brings Solo level with version 0.1.58 of the server and the normal app: small fixes.

- **The "Tonight's plan" row in Your bed is readable on a phone again**, and the practice bed no longer says Orion moves it.
- After "Fix this night", the Sleep tab no longer says you were asleep longer than you were in bed.
- After a single night, Sleep History shows that night's time in bed instead of "Last 1 nights … on average".
- Autopilot no longer says "1 nights", and "Start over" names the number of learning nights you actually set.
- With an Orion: sleep stages that arrive a second time no longer overlap the first version, so a night's stage totals are not
  counted twice.

## 0.1.7

Still **experimental**: tested on simulated beds only so far. Keep your bed's own app or remote at hand. Coming from 0.1.6? The update
comes in the app. This version brings Solo level with version 0.1.56 of the server and the normal app: fixes from a full review of
the app.

- **An edit to your rhythm or schedule is no longer undone by leaving the tab.** Changing a temperature or a time and quickly
  switching tabs no longer brings back the earlier value.
- Turning off a side that was on by hand now also stops a hot or cold flash, so the side really goes off.
- After turning a side back on during the day, the app now says "Tonight is back on" instead of "Back on" while the side is still
  off.
- A suggestion you applied is no longer offered again one step further.
- Suggestions for your bedtime and wake time no longer count "nights" of only a few minutes (a lie-down, a nap, a pet on the bed),
  which could suggest moving your wake time to the evening.
- Opening an older night from Sleep, History shows that night's review, not last night's.
- "Fix this night" is no longer an hour off on the nights the clocks change.
- Sleep history no longer shows an average like "7 h 60".
- The wake time under tonight's chart no longer prints over the hour before it.
- A morning card that could not be put away comes back and says so.
- "How did the temperature feel?" no longer says "Noted" or "Saved" for an answer that could not be saved; it asks again instead.
- When your work days go back to Monday to Friday, your rhythms are called "Weeknights" and "Weekends" again.

## 0.1.6

Still **experimental**: tested on simulated beds only so far. Keep your bed's own app or remote at hand. Coming from 0.1.5? The update
comes in the app. This version brings Solo level with version 0.1.55 of the server and the normal app.

- **In bed again after the bed lost sight of you.** With a bed that notices you: when your side turned off while you lay in because
  the bed read empty, it now comes back on at your wake temperature once you are seen in bed again within the hour (and stay five
  minutes). Tonight shows it as "Back in bed", with Turn off. It never does that after "I'm up", Off, or a side you turned off by hand.
- **With an Orion: the Sleep page says when Orion is still recording your night**, and picks its sleep stages up within a minute or
  two once that recording has ended. To get them sooner, end sleep tracking in the Orion app.

## 0.1.5

Still **experimental**: tested on simulated beds only so far. Keep your bed's own app or remote at hand. Coming from 0.1.4? The update
comes in the app. This version brings Solo level with version 0.1.54 of the server and the normal app: a simpler app, with nothing
removed and your choices kept.

- **The Rhythm tab is shorter.** Bedtime and wake are up front. The timing settings are under "Timing details", with one line that
  says when pre-conditioning begins.
- **One name for each thing.** The "Too hot" tap is now "Too warm" (as in the morning check-in), the "More" tab is "Settings", and
  "Usually in bed" is "Bedtime".
- With a bed that notices you: in Settings, Sleep data, the "after N minutes" timings are under one line, Timings.
- "Night screen by default" now only shows if you have it on. The Night screen button on Tonight opens the night screen at any time.

## 0.1.4

Still **experimental**: tested on simulated beds only so far. Keep your bed's own app or remote at hand. Coming from 0.1.3? The update
comes in the app. This version brings Solo level with version 0.1.53 of the server and the normal app.

- **Off after the night is over is shown, and can be undone.** Off pressed once your night has ended now shows as "stays off tonight"
  with an undo, and turning your side back on brings tonight back.
- **Lying in:** a long lie-in now finishes properly in Sleep. It could stay "in progress" with the time in bed cut short. A momentary
  empty reading at the end of the night no longer ends the night under someone still asleep.
- **Sleep stages: the bed's own estimate is steadier.** Stages come in stretches instead of 5-minute flickers, and deep sleep is no
  longer placed in the early morning. It is still a rough guide.
- **Pre-conditioning can start 15 minutes before bedtime** (it was 30, 45 or 60).
- A wake time of 12:00 noon or later is refused with a clear message.

## 0.1.3

Still **experimental**: tested on simulated beds only so far. Keep your bed's own app or remote at hand. Coming from 0.1.2? The update
comes in the app. This version brings Solo level with version 0.1.52 of the server and the normal app.

- **Lying in: a short trip out of bed no longer ends your night.** Your side turns off after 3 minutes out of bed and comes back if
  you are in bed again within 15 minutes. Still out after that, the night ends as before. The 3 minutes can be changed under
  Settings, Sleep data. A bed sensor that drops out for a few seconds no longer ends a lie-in either.
- **Sleep: better stage sources first.** Orion's own sleep staging is shown first, and the bed's own estimate only on nights without
  it. The estimate is labelled for what it is, a rough guide worked out from the bed's heart rate, breathing and movement, and can be
  turned off under Settings, Sleep data. With Orion's staging, the time you fell asleep and the time asleep now match it.
- **Orion's sleep staging arrives by itself** once each night is over, while the app is running. You no longer need to open the Sleep
  screen for it.
- **Sleep: changing the bed yourself counts as being awake.** "Fell asleep" is no longer placed before a change you made to the bed,
  and the bed's stage estimate shows that time as awake.
- **Off works after a side was turned back on by hand.** Once the night had ended and you turned your side back on, "off" was recorded
  but the side stayed on. It now goes off right away, and the coming night stays as planned.
- Updated libraries, including security fixes.

## 0.1.2

Still **experimental**: tested on simulated beds only so far. Keep your bed's own app or remote at hand. Coming from 0.1.1? The update
comes in the app.

- **What your bed can do without a server** is in one table at the top of [the guide](https://github.com/Ncbudd/ember-tide/blob/main/docs/solo.md):
  whether it carries on with the phone off, starts when you get into bed, has sleep history, and takes changes from away from home.
  "What works with your bed" in the app says the same, and what happens after a week without the phone (Orion).
- **Orion:** sleep stages land on the right night. A guest's phone takes only its own side. Signing out also ends the session at
  Orion. Degrees follow your phone. A wrong key says "Orion didn't accept that key", and low water says "Check the water".
- **Eight Sleep Pod:** a side in away mode is said plainly, and the Pod's own alarms are left alone. After a move to a server the
  Pod no longer keeps Solo's temperatures, and its own schedule survives a move to a server and back.
- **BedJet:** heat stops at 40 °C (104 °F), it can be warmed again after cooling, a unit that is off can be set up, and a BedJet V2
  gets a plain message.
- **OOLER:** gets its plan before it is switched off, is switched off at the end of the night even when the last plan could not be
  written, and is left alone while it cleans.
- **Home Assistant thermostats and Sleepme:** an Eight Sleep side is no longer turned on again at its old temperature, and "please
  slow down" from Sleepme is no longer reported as "can't be reached".
- **Android 11 and older:** the app says to turn on Location when it looks for a Bluetooth bed.
- When this phone is not the one moving your bed, the note saying so stands at the top of Tonight.
- Back from a server and set up again, the app opens on Tonight (it opened on the "Move to a server" page).

[Full version or Solo?](https://github.com/Ncbudd/ember-tide#which-version) · [What each bed needs, limits, and how to move to a server](https://github.com/Ncbudd/ember-tide/blob/main/docs/solo.md).

## 0.1.1

Still **experimental**: tested on simulated beds only so far. Keep your bed's own app or remote at hand.

- **Updates in the app.** When a newer version is out, tap **Update** on Tonight or in Settings → Your bed. The app downloads and checks it, and
  Android asks you to confirm. The first time, tap **Settings** in Android's message and allow this app. Your plan and nights stay.
- **Check for update** in Settings → Your bed looks right away.
- No update is offered while your bed is in use.

**Coming from 0.1.0?** That version can't update itself yet. Download the file below on your phone and open it: it installs over the old one and
keeps everything. From then on, updates come in the app.

[Full version or Solo?](https://github.com/Ncbudd/ember-tide#which-version) · [What each bed needs, limits, and how to move to a server](https://github.com/Ncbudd/ember-tide/blob/main/docs/solo.md).

## 0.1.0

The first version, **experimental**: tested on simulated beds only so far. Keep your bed's own app or remote at hand.

- **No server.** Install the app, pick your bed, say when you sleep and how warm you like it.
- **Orion** (sign in or key), **Sleepme Dock Pro**, **Eight Sleep Pod with free-sleep**, **BedJet 3**, **OOLER**, and any bed in your **Home Assistant**.
- Orion, the Pod and the OOLER keep your plan, so the night goes on with the phone off. For the others, leave the phone on its charger.
- A practice bed to look around first.
- **Move to a server** later and keep your plan, settings and nights.

[What each bed needs, limits, and how to move to a server](https://github.com/Ncbudd/ember-tide/blob/main/docs/solo.md).
