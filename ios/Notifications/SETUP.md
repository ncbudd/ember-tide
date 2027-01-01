# Notifications: what is wired, what is left

Built, embedded and tested by `.github/workflows/ios.yml` without a signing team: the server's own encryption, the real
push relay, the extension and the buttons, with the simulator standing in for Apple's delivery. Sending to a real
iPhone needs the owner of the Apple developer account (below).

## How a message gets here

1. The person presses "Turn on" (Settings → On this phone, the welcome, or Me in the Simple app). Only then does iOS ask.
   The app gets this phone's address from Apple, makes a pair of keys and gives the server the address and the public one
   (`POST /api/notify/me/push`, `kind: apns`).
2. The server encrypts each message for this phone alone (RFC 8291, `core/embertide/webpush.py`) and hands it to the push
   relay, which gives it to Apple. Neither can read it: what they carry says "Ember & Tide: New message" and the
   encrypted text.
3. iOS runs the extension in this folder before it shows anything. It decrypts the message and puts in the words, the
   urgency and the buttons. What it can't read keeps the neutral words: never the encrypted text.
4. A button is carried out by the app in the background, with the person's own sign-in, once, and never for a night that
   is over. What came of it is said in a short notification, or at the bottom of the screen when the app is open.

| Piece | Where |
| --- | --- |
| Keys, decryption, what a message says, looks like and does, keeping the server's list in step | `EmberKit/Sources/EmberKit/Push/` (tests: `PushTests`, `PushServerTests`) |
| The extension (`EmberTideNotifications`) | `Notifications/NotificationService.swift` |
| Talking to iOS, the page and the welcome step, where a tap goes | `App/Notifications/` |
| Apple's part in the tests | `scripts/push-relay.mjs`; messages made with the server's own code: `scripts/push-vectors.py` |

## Where things are kept

- The private key and whose messages this phone gets: one Keychain item in `$(AppIdentifierPrefix)app.embertide.shared`,
  readable after the first unlock, on this device only. The extension reads that item; it does not get the app's sign-in.
  Until the phone is unlocked for the first time after a restart, notifications keep the neutral words.
- Signing out, another person, another server or "Turn off" takes the phone off the server's list, throws the keys away
  and removes what was still on the Lock Screen.
- A shown notification carries the encrypted text, not the words: a tap or a button reads it again.

## Left for the owner of the Apple developer account

1. **App IDs.** Register `app.embertide.notifications` with Keychain Sharing (group `app.embertide.shared`). Give
   `app.embertide` the capabilities **Push Notifications** and **Time Sensitive Notifications**. With automatic signing
   and a team in `ios/project.yml` Xcode does both. Without Time Sensitive everything works, but urgent messages
   don't come through a Focus: then also take `com.apple.developer.usernotifications.time-sensitive` out of
   `ios/project.yml`, or signing fails.
2. **Apple's sending key** (a `.p8` file) for the push relay: make it under Keys on Apple's developer site, for both
   sandbox and production, and give it to the relay as `relay/README.md` says (`APNS_KEY`, `APNS_KEY_ID`,
   `APNS_TEAM_ID`). It belongs there and nowhere else: not in this repository and not on anybody's own server.
3. **On a real iPhone, once:** "Turn on", "Send a test" with the app closed and the phone locked, "Turn it off" from
   the Lock Screen, one message while a Focus is on, and one from TestFlight (that build uses Apple's production
   service, one from Xcode the sandbox; the app tells the server which by itself).

## What the simulator can't show

`simctl push` puts a push straight on the screen: it does not start the extension (Xcode 26.3, iOS 26.2; the
simulator's log shows the push being added as it is, and the installed extension never running), and a simulator on a
hosted runner gets no address from Apple. So in the UI tests the app, in debug builds only, runs the extension's own class
on each push and lets iOS show the result (`--et-push-stand-in`), and brings an address (`--et-push-token`). Everything
after that is real: the notification, its buttons, and what they do to the bed. What only a real iPhone shows is iOS starting the
extension and the extension reading the keys while the phone is locked. `testWhatASimulatorDoesItself` tells when a later
Xcode changes this.

Nothing here uses Firebase, and the app asks for no background mode: every message is a visible notification.
