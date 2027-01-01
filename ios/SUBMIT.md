# Getting the app into the App Store

Everything that can be done without an Apple developer account is done and tested by
[`ios.yml`](../.github/workflows/ios.yml): the app, the watch app, and on every full run a release build for real
devices that is looked over the way App Store Connect does (`scripts/check-release.py`). Signing and uploading is one
press ([`ios-release.yml`](../.github/workflows/ios-release.yml)); it has never run, because it needs the account. The
steps below are the ones only the owner of that account can take. The texts to paste are in [STORE.md](STORE.md).

No Mac is needed for any of it. A real iPhone is: for TestFlight before the first version goes out (step 8).

## 1. Join the Apple Developer Program

On developer.apple.com, 99 US dollars a year. **As a person or as a company?** The App Store shows the seller's legal
name: with an account for a person that is the person's own. Only an organization (with a D-U-N-S number) shows a
company's name. This can't be hidden, and changing it later means moving the account.

Accept the agreement that App Store Connect shows afterwards (Business, for free apps).

## 2. Register the five parts

On developer.apple.com → Certificates, Identifiers & Profiles → Identifiers → **+** → App IDs → App. "Explicit", with
exactly these names and ticks:

| Bundle ID | Tick |
| --- | --- |
| `app.embertide` | HealthKit, and in it Background Delivery; Push Notifications; Time Sensitive Notifications |
| `app.embertide.widgets` | nothing |
| `app.embertide.notifications` | nothing |
| `app.embertide.watchkitapp` | nothing |
| `app.embertide.watchkitapp.widgets` | nothing |

Keychain groups need no tick. If Apple says that a name is taken, stop: the names are in `ios/project.yml`,
`scripts/check-release.py` and the relay's `APNS_TOPIC`, and all of them have to change together.

## 3. Make the app's page

App Store Connect → Apps → **+** → New App: iOS, name "Ember & Tide", language English (U.S.), bundle ID
`app.embertide`, any SKU (for example `ember-tide-ios`). If the name is taken, pick another one here; the name under the
icon stays as it is.

## 4. Two keys

- **For uploading.** App Store Connect → Users and Access → Integrations → App Store Connect API → Team Keys → **+**,
  role **Admin**. The `.p8` file can be downloaded once. On GitHub, in this repository's settings: make an environment
  `app-store` with yourself as required reviewer and only the branch `main` allowed, and in it
  - the secrets `ASC_KEY_ID`, `ASC_ISSUER_ID` (both are shown next to the key) and `ASC_KEY_P8` (the whole text of the
    file); and, because this repository's logs are public, `APPLE_OWNER_NAME`: your name the way Apple writes it, so
    that GitHub blacks it out should it ever turn up in one,
  - the variable `APPLE_TEAM_ID` (ten letters and digits, on developer.apple.com under Membership details).
- **For notifications.** developer.apple.com → Keys → **+** → Apple Push Notifications service, for sandbox and
  production. Give it to the push relay as [`relay/README.md`](../relay/README.md) says and deploy the relay. Without
  it the app works and "Turn on" under notifications does not.

Never put either file into the repository, an issue or a chat.

## 5. Build it

GitHub → Actions → **iOS release** → Run workflow, from `main`, version `1.0.0`:

1. once with "Upload" off: signs the app and looks it over, sends nothing;
2. then with "Upload" on. Within an hour or so the build is in App Store Connect under TestFlight.

What may go wrong the first time, since nobody could try it: "Cloud signing permission error" means that the key's role
is not Admin or an agreement is waiting; "No profiles for … were found" that one of the five names in step 2 is missing
or lacks a tick.

## 6. A server for Apple's reviewers

Apple wants to try everything. The public demo has no sign-in, and so no watch app, Apple Health, notifications or
account deletion. So the reviewers get a server of their own, with a simulated bed and two weeks of made-up nights. On
any computer with Docker, in a folder with this repository:

```sh
docker volume create et-review
docker run --rm -i -v et-review:/data ghcr.io/ncbudd/ember-tide:latest python - /data < ios/scripts/seed-review.py
docker run -d --name et-review --restart unless-stopped --memory 512m -p 8797:8790 -v et-review:/data \
  -e ET_BED=sim -e ET_AUTH=on -e ET_TZ=America/New_York -e ET_PUBLIC_URL=https://review.example.com \
  ghcr.io/ncbudd/ember-tide:latest
docker exec et-review python -m embertide setup-code
```

Put an https address in front of it ([remote access](../docs/remote-access.md)) and fill that in for
`review.example.com`. Open the server **on the home network** with the setup code, make the account `review` for Alex,
with a password you use nowhere else. Then make a second one, `review2`, for Sam, and give it the role **Owner** as well
(Studio → Settings → People and access). Apple tries the account deletion, and a server's only owner can't delete
their account while others have one. With two owners it works with either, and the other one is there to go on with. The
address, both names and both passwords go into App Store Connect, under "Sign-in information" and in the review notes,
and nowhere else. If a reviewer has deleted one of them, make the server again.

Never point this server at a real bed or a real household's data. Take it down when the review is over and make it again
for the next one (the nights get old).

## 7. Fill in the page

Paste from [STORE.md](STORE.md): texts, pictures, App Privacy, age rating, review notes. Choose the build.

## 8. Try it on a real iPhone

Install TestFlight on an iPhone, add yourself as an internal tester, and go through what no simulator can show:

- [ ] Sign in to your own server at home, and away from home.
- [ ] Settings → On this phone → Turn on → Send a test, with the app closed and the phone locked. Press "Turn it off" on
      a real one. One message while a Focus is on.
- [ ] Settings → Watch or ring: allow Apple Health, look at the next morning whether the night came in.
- [ ] Siri: "Hot flash in Ember & Tide". A Home Screen widget and a Control Center button.
- [ ] With an Apple Watch: open the phone app once while signed in, then the watch app. Change the temperature, start
      and stop a flash, add the Smart Stack widget and a complication.
- [ ] Hot flash on Tonight, a few times, also right after getting out of bed: it starts at every press. (In the simulator
      one press in more than a thousand lit the button up and did nothing; nobody could make it happen again.)
- [ ] One whole night.

## 9. Send it in

App Store Connect → the version → Add for Review → Submit. Choose "Manually release this version", so that nothing goes
out before you say so. Apple usually answers within a few days; most first answers are questions, and the answer goes into the same page.
