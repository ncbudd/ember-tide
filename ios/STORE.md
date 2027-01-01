# The App Store page

What to paste where in App Store Connect. The steps around it are in [SUBMIT.md](SUBMIT.md). `scripts/check-store.py`
checks the lengths.

## Name

Ember & Tide

## Subtitle

Your bed's temperature plan

## Promotional text

Cooler for deep sleep, warmer before you wake, and one big button for a hot flash at 3 AM. For heated and cooled beds that run on your own Ember & Tide server at home.

## Description

Ember & Tide follows a temperature plan for your heated or cooled bed through the night: a little cooler for deep sleep, warmer before you wake. Each side of the bed has its own plan, and the night starts when you actually get in.

THIS APP NEEDS AN EMBER & TIDE SERVER
The app is the remote control for a free program that you run at home, on a small computer that is always on. No server yet? Tap "Look around in the demo" on the first screen: a made-up bed with made-up nights, no account needed.

AT NIGHT
• Hot flash or cold flash: one big button. The bed changes quickly and eases back by itself.
• Warmer and cooler, made to be found half asleep.
• A plain night screen with large numbers, in red if you like.

YOUR PLAN
• Draw your night: falling asleep, deep sleep, the small hours, waking up.
• Different plans for work days and days off.
• Each person decides what their partner can see and change.

YOUR MORNING
• How you slept, next to what the bed did.
• Tell it how the night felt, and it suggests small changes you can take or leave.
• Your nights stay in your own home.

AT HOME ON YOUR IPHONE
• Apple Health: share the sleep and heart rate you choose with your own server, and write your nights back if you want to.
• Apple Watch app, Smart Stack widget and complications.
• Home Screen and Lock Screen widgets, Control Center buttons, and a card on the Lock Screen while a flash runs.
• Siri and Shortcuts.
• Notifications that only your phone can read.

No account with us, no ads, no tracking, nothing to buy.

Which beds it works with is listed on the support page. Ember & Tide is an independent community project, not affiliated with or endorsed by any maker of beds or mattress toppers. It is for comfort only and is not a medical device. Talk to a doctor before making medical decisions.

## Keywords

mattress,topper,cooling,heating,hot flash,night sweats,menopause,sleep,smart bed,self hosted,warm

## What's New

The first version for iPhone, iPad and Apple Watch.

## The other fields

| Field | Answer |
| --- | --- |
| Support URL | `https://github.com/Ncbudd/ember-tide/blob/main/docs/troubleshooting.md` |
| Marketing URL | `https://github.com/Ncbudd/ember-tide` |
| Privacy Policy URL | `https://github.com/Ncbudd/ember-tide/blob/main/docs/privacy.md` |
| Category | Health & Fitness; second: Lifestyle |
| Price | Free |
| Copyright | the year and the seller's name as you want it shown |
| Content rights | no third-party content |
| Encryption | answered in the app (`ITSAppUsesNonExemptEncryption`): only what iOS brings along |
| Regulated medical device | No |
| EU trader status | your own declaration; a free hobby project without income is usually "not a trader" |
| Sign-in required for review | Yes: see the review notes |

**Age rating.** No to everything about violence, sex, drugs, gambling, contests, user-generated content, messaging,
advertising and web access. Yes to health or wellness topics (sleep and comfort; no diagnosis, no treatment). No
parental controls and no age check in the app.

**App Privacy: "No, we do not collect data from this app."** Apple means data that leaves the phone in a way that lets
the makers of the app read it. What this app sends goes to the person's own server. The push relay passes on
encrypted messages and keeps neither them nor the phone's address. The demo is not about the person: it forgets
everything within the hour. It is the account owner's statement, so read [the privacy page](../docs/privacy.md) first,
and change the answer if the app ever talks to something else.

## Pictures

`[only:Shots]` at the end of a commit message takes the iPhone's and the iPad's (artifacts `ios-store-iPhone`,
`ios-store-iPad`), `[only:WatchStoreShots]` the watch's (artifact `ios-watch`, the folder of the largest watch). All are
of a made-up household. App Store Connect takes the largest size of each and makes the others itself.

| For | Size in pixels | In this order |
| --- | --- | --- |
| iPhone 6.9" | 1320 × 2868 | tonight, flash, rhythm, sleep, history, tonight-dark |
| iPad 13" | 2064 × 2752 | tonight, rhythm, sleep, settings |
| Apple Watch | 422 × 514 | in-bed, evening, hot-flash, other-side |

## Review notes

Ember & Tide is the remote control for a server that people run in their own home, next to their heated or cooled bed.
We host nothing for them and there is no account with us.

WITHOUT AN ACCOUNT: on the first screen tap "Look around in the demo". It opens a public demo with a made-up bed. Tap a
name, then try Tonight (Warmer, Cooler, Hot flash), Rhythm, Sleep and Settings. It starts over every hour.
(The demo follows New York time. Late in the evening and at night it opens on the plain night screen: "Exit night screen"
leads to the rest.)

WITH THE REVIEW ACCOUNT (needed for the Apple Watch app, Apple Health, notifications and account deletion, which the
public demo leaves out): type the address below on the first screen, then sign in with the name and password given under
"Sign-in information". The bed behind it is simulated.
Address: (the review server's address)

Apple Watch: open the iPhone app once while signed in. The watch app then signs itself in within a few seconds.
Apple Health: Settings, Watch or ring. Everything is off until the person turns it on, for each kind of data separately.
Writing nights to Apple Health is a separate switch further down on that page.
Deleting an account: Settings, Account, Delete account. It works with the review account. To go on afterwards, sign in
with the second one: (name and password of the second account)

Plain http: the server usually runs on the home network, where it has no certificate. The app accepts plain http only
for addresses inside a home network, and insists on https for any other (NSAllowsArbitraryLoads is there for the former).
Local network: asked for when the address is one at home.
AI: the app itself talks to no AI service. The owner of a server can connect one there, which is off by default.
