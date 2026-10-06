# Per-app audio output: industry conventions (2026-10-06)

## What the field does
- **SoundSource (Rogue Amoeba, category leader):** menu-bar popover; system devices on top, then one row per app (meter, volume, mute, boost, output selector). List auto-populates with apps playing now / in the last 60 s, plus pinned favourites. Vocabulary: "output", "device"; never "route". Weakness: plugin install with admin password, v6 dropout complaints. <https://rogueamoeba.com/soundsource/>, <https://mjtsai.com/blog/2025/12/04/soundsource-6/>
- **Loopback / Audio Hijack:** wire/block graphs, for podcasters and producers. Rogue Amoeba keeps the graph out of SoundSource.
- **Windows 11 Volume Mixer:** one row per app, expand for an "Output device" dropdown defaulting to "Default". Remembers device, forgets volume; complaints that it's buried. <https://www.digitalcitizen.life/how-to-set-apps-volume-and-device-preferences-on-windows-11/>
- **New process-tap Mac apps (FineTune, Fader, Swara, MacMix, Fabar):** menu-bar popover, auto-appearing per-app rows, slider + device picker with "follow system default". All converged on SoundSource's layout. Onboarding = "grant permission when prompted". <https://cdn.jsdelivr.net/gh/ronitsingh10/finetune@main/README.md>
- **Background Music:** per-app volume only, no per-app device.
- **Linux:** pavucontrol per-stream rows with "on [device]" dropdown (beginners find it opaque); Helvum/qpwgraph patchbays for enthusiasts.
- **Apple:** Control Center AirPlay "select a speaker…to play the current audio on"; AVRoutePickerView = flat device list with a checkmark. <https://developer.apple.com/documentation/avkit/avroutepickerview>
- **Spotify Connect:** "Connect to a device" list, then "Listening on [device]".

## Conclusions
1. **Dominant convention:** one row per currently-playing app with volume and a device picker on "Default". The app is the subject; the device is its property ("Spotify plays on AirPods").
2. **Graphs are a pro-tool pattern** for many-to-many wiring. SoundSplit is one-to-one; a diagram adds reading cost and breaks with 6+ apps in a popover.
3. **Recommendation:** drop "route" as the mental model. Main surface = list of apps, playing first, pinnable; row = icon, name, live meter, volume, "Plays on: AirPods Pro ▾" (AirPlay-style list with checkmark; first item "Same as Mac · MacBook Pro Speakers"). Keep the travel visual as feedback only (onboarding Jump; row → chip travel on change; tiny flow indicator).
4. **Where we beat the leaders:** zero install friction (one permission, no driver); the only real onboarding to the aha; playing-now detection before permission; plain language; calm typed recovery + self-relaunch; remember device *and* volume per app.
5. **Don't reinvent:** no "add route" form; standard checkmark picker, not a spatial chooser; group helper processes under their app; skip EQ/boost/multi-output.
