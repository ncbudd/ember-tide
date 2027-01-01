# Privacy

*For the Ember & Tide apps for iPhone, iPad, Apple Watch, Android and Wear OS, and for the server they belong to.
Version of January 1, 2027.*

**In short: your data is on your own server, in your own home. The people who make Ember & Tide can't see it, and the
apps send them nothing.** There are no accounts with us, no ads, no analytics and no trackers. We run two things ourselves, a relay
for notifications and a public demo; what they handle is written below.

(**Ember & Tide Solo** needs no server: what this page says about the server is on your phone there.)

## What the app handles, and where it goes

The app is a remote control for an Ember & Tide server that you, or someone in your household, runs. Everything below
goes from the app to that server and is kept there.

- **Your bed:** temperatures, plans, who is in bed and when, and the nights that come out of it.
- **What you tell it:** your name or nickname, how a night felt, notes, settings.
- **Health data, only if you turn it on, for each kind separately:** sleep, heart rate, resting heart rate, breathing
  rate, blood oxygen, wrist or skin temperature, body temperature, workouts, caffeine, steps, active energy and weight,
  from Apple Health or Health Connect; on Android also heart rate variability. It is used to show your nights and to
  tune your bed's temperature. It is never used for advertising and never sold.
- **From an Android phone, only if you turn it on, each thing separately:** whether you are at home and roughly how far
  away, whether it is charging, your steps, your alarm, and when your first appointment starts. Never a place on the map
  and never what the appointment is. The iPhone app has nothing like this.
- **Your sign-in:** kept in the phone's own protected storage. A watch or a widget gets a key of its own that can do less.

If you turn on writing, the app also puts your nights from your server into Apple Health or Health Connect. What other
apps read there is decided by you, in the phone's settings.

## Who can see it

The owner of the server and, as far as each person allows it, their partner. Whoever runs the server can technically
read everything on it, as with any computer at home.

## When something leaves your home

Only these. All but the typefaces are for you or the server's owner to decide:

| What | Goes to | When |
| --- | --- | --- |
| Notifications | our relay, then Apple or Google | When you turn on notifications. Each message is encrypted on your server for your phone alone. The relay and Apple or Google can't read it. |
| Notifications by ntfy, Home Assistant or a webhook | the service you set up | When the owner sets it up. These are not encrypted for your phone alone. |
| Notifications in a browser | your browser's maker | When you turn them on there. Encrypted for your browser alone. |
| A calendar or Home Assistant | the address the owner entered | When the owner connects it. Your server reads from there. |
| An AI model | the provider the owner chose, or a model at home | Off until the owner connects one. Then questions, and the sleep and health data needed for an answer or a review, go to that provider, under its terms. |
| An AI app you connect yourself | the company that runs it | When you make a key for it. It can then read your own nights and settings from your server, and change things only if you allowed that. |
| Watch and ring accounts (Oura, Whoop, Withings, Polar, Garmin) | that maker | When you connect your account. Your server asks for your data there. |
| The bed's maker | that maker's service | When the owner runs the bed through the maker's cloud instead of the home network. |
| Looking for updates | GitHub | Once in a while the server asks for the newest version number. Can be switched off. The Android app downloads an update from there when you say so. |
| The typefaces | Google Fonts | When the web page or the Android app is opened. Google sees your internet address, as with any website. The iPhone, iPad and watch apps don't do this. |

**What our relay keeps:** an identifier and a key for each server, when it signed up, a scrambled form (a hash) of the
internet address it signed up from, and how many messages it sent, for two days. It doesn't keep messages or your
phone's push address. It runs at Cloudflare, which handles the connections.

**The public demo** ("Look around in the demo") has a made-up bed and made-up nights. What you change there is deleted
within the hour. Please don't type anything personal into it.

## Deleting

- **Your account on a server:** Settings → Account → Delete account. You choose whether your nights go too.
- **The app:** signing out ends your sign-in and takes it off the phone, together with the keys of your watch and widgets. If you
  connected Apple Health or Health Connect, the phone still remembers what you chose to share and what has been sent, for
  when you sign in again. "Disconnect" on that page clears what was noted about sending; deleting the app removes all of it.
  Sign out before you delete the iPhone app: iOS can keep a sign-in in its protected storage after an app is gone.
- **Everything:** the server's owner deletes its data folder. There is no copy anywhere else, except in backups they made
  and at the services above that they turned on.
- What was written to Apple Health or Health Connect can be removed on the same page in the app, or in the phone's
  settings.

## Children

Ember & Tide is not meant for children under 13.

## Changes and questions

Changes to this page are kept in [its history](https://github.com/Ncbudd/ember-tide/commits/main/docs/privacy.md).
Questions: [Discussions](https://github.com/Ncbudd/ember-tide/discussions), or privately the way
[SECURITY.md](../SECURITY.md) describes.
