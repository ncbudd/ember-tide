# Using Ember & Tide

What it can do and where to find it, once it's [installed](install.md). Every term is also explained in the app under
**Studio → Help**, which you can search. No bed yet? The simulator does all of this too.

## The four places you'll use

| Where | Good for |
|---|---|
| **Phone app** (Android app, or the web app on an iPhone) | Every day: Tonight, Rhythm, Sleep and Settings |
| **Studio** (`http://<server>:8790/studio` on a computer or tablet) | Setting things up, sensors, history and details |
| **Bedside dial, watch, widget** | A quick change in the dark |
| **Home Assistant** | Automations and voice |

Everyone picks **Simple** (temperature, flashes and an easy schedule) or **Full** (charts, the story of the night, every setting) in
Settings.

## Your first week

1. **Set your rhythm.** On **Rhythm**, choose a bedtime, a wake time and a temperature for each part of the night: Wind-down,
   Fall asleep, Deep, Late night, Warm wake. Work nights and days off can differ.
2. **Get into bed.** Your side gets ready before bedtime, and the night starts when the bed notices you. If it hasn't,
   open **⋯** on Tonight and start it yourself.
3. **Adjust as you go.** Tap **+** or **−** on Tonight. The change lasts until the next part of the night; the line under the buttons
   switches it to the rest of the night. To change every night, edit your rhythm.
4. **Answer the morning question** (too warm, just right, too cold). It is the strongest signal Autopilot gets.
5. **After about 7 nights** Autopilot knows what is normal for you and starts suggesting small changes.

## I want to…

| I want to… | Do this |
|---|---|
| Cool down fast | **Hot flash**: 15 minutes of cold, then back to your plan |
| Warm up fast | **Cold flash**: 15 minutes of warmth, then back to your plan |
| Turn my side off for an hour | Tonight → ⋯ → **Pause for an hour** |
| Turn my side off until tomorrow evening | Tonight → ⋯ → **Off tonight** (**+** or **−** brings it back). Pressed in the morning after the night is over, it is for the coming night: Tonight says "Your side stays off tonight", and **Undo off tonight** or turning the side on takes it back |
| Go away for a few days | Tonight → ⋯ → **Away for a few days**, then **I'm back** |
| Take a nap | Tonight → **Turn on now**, with a timer |
| Get up earlier just once | **Wake up earlier tonight**, offered when your calendar has an early start |
| Have a guest | **Guest mode** (Tonight ⋯, or Studio): on, off and a temperature. Nothing about that side is recorded |
| Share the bed with a pet | Settings → **Pets on the bed** |
| Sleep alone, or use the whole bed as one | Settings → **Bed layouts** |
| Decide what my partner may change | Settings → **Sharing with your partner** |
| Invite someone | Studio → Settings → **People and access**: a one-time link to set their own password |
| See how I slept | **Sleep** on the phone; Studio → **Nights explorer** for every number |
| Be told less | Settings → **Notifications**: Quiet while I sleep and four switches (Morning summary, Reminders and questions, Problems, Care reminders), with every single kind still under **Choose one by one** |
| Follow the care schedule | Settings → **Care** |
| Get my data out | Studio → **Data export** (CSV or JSON Lines) |
| Delete my account | Settings → **Account** → **Delete account**. Your nights stay on the server unless you switch on **Also delete my nights and what was learned about me**. The only owner first makes someone else an owner, or removes the other accounts |

## Autopilot

Autopilot notices when you seem too warm or too cold. You choose how far it goes:

- **Off:** never changes anything.
- **Suggest:** notes what it would do and offers changes in the morning.
- **Act:** makes small changes during the night, inside your limits: lowest and highest temperature, biggest change, number of
  changes, and which parts of the night it may touch.

Your own change always wins for a while (30 minutes unless you change it), and every decision comes with its reason in Studio → **Autopilot**.

## Bedside dial

An [ESPHome dial](../hardware/dial-stand/) (Elecrow CrowPanel 2.1") that works through Home Assistant. Set it up in Studio → Integrations →
Dials, which writes the configuration for you.

- **Turn** to change the temperature. **Press** to send it straight away, or to go back Home from another page.
- **Swipe** between Home, Flash, Tonight and Rhythm. On Rhythm, turn to change a part of the night and press to save it.
- **Power button:** tap twice to turn your side off for tonight, once to turn it on. During a flash it stops the flash.
- **Tap the name** to switch sides. Your partner's side follows what they chose to share.
- In the morning it asks how the temperature was.

## Watch, widget and Quick Settings

The Wear OS app has your side, both flashes and your partner's side if shared, and changes to big, dim buttons while you're in bed. There is
also a watch tile, a phone widget and a **Hot flash** Quick Settings tile. Setup: [Android](android.md).

## Better data (all optional)

The bed works on its own. Add only what you already have:

- **Watch or ring:** Health Connect on Android; Oura, Garmin, Withings, WHOOP and Polar straight from their cloud
  ([how](integrations.md)).
- **In-bed sensors:** mmWave radar, a bed scale, a pad or motion sensor, in Studio → **Devices & calibration**. They vote with the bed's own sensor.
- **Room and leaks:** temperature, humidity and leak sensors. If a leak sensor reports water, both sides turn off until you clear it.
- **Your phone:** home or away, next alarm and calendar busy times, each with its own switch.

## Connect other things

- **Home Assistant:** a thermostat per person, flash buttons, in-bed sensor and more ([setup](install.md#home-assistant-on-another-machine)).
- **Voice:** Siri, Google Assistant, Alexa or Assist ([Talk to your bed](voice.md)).
- **Ask:** questions about your nights in Studio → **Insights & Ask**, with an AI model you choose ([AI models](ai-models.md)).
  Without a model it uses the built-in analysis and nothing leaves your home.
- **Your own AI app:** Claude, Copilot, Cursor and others ([MCP](mcp.md)).

## If something looks wrong

Start with Studio → **Help → Troubleshooting**, then [Troubleshooting](troubleshooting.md). Help also shows your version and recent app
errors, which make a [bug report](https://github.com/ncbudd/ember-tide/issues/new/choose) much easier to answer.
