# Swan

<img src="Orbit/Assets.xcassets/AppIcon.appiconset/Orbit.png" width="88" alt="White swan on dark water">

I got a JRING-compatible smart ring in a white elephant gift exchange. I wanted to see what I could build with it, so I made Swan, a SwiftUI app I use to track movement, pulse, and sleep.

I got a head start from [@saksham2001](https://github.com/saksham2001)’s [Smart-Ring-Protocol](https://github.com/saksham2001/Smart-Ring-Protocol) and [PulseLoopiOS](https://github.com/saksham2001/PulseLoopiOS). If you’ve got an inexpensive smart ring and want to hack together your own take on an Oura Ring, I hope Swan gives you a starting point.

<p align="center">
  <a href="https://raw.githubusercontent.com/ljgries/Swan/main/docs/Swan.mp4"><img src="docs/Swan.webp" width="286" alt="Swan opens from its widget, shows the swan clock, then switches from movement to pulse, sleep and a 30-night chart."></a>
</p>

<p align="center">
  <a href="https://raw.githubusercontent.com/ljgries/Swan/main/docs/Swan.mp4">15-second walkthrough (MP4)</a> · <a href="docs/README.md">Still screenshots</a>
</p>

The walkthrough uses sample data in the iPhone simulator. The opening shows the widget on a staged Home Screen.

## Where to buy a ring

Mine was sold as **SMART RING**. The [JRING protocol author](https://github.com/saksham2001/Smart-Ring-Protocol#readme) links to [this ring on AliExpress](https://www.aliexpress.us/item/3256810466598469.html). There’s also a [JRing Smart Ring listing on eBay US](https://www.ebay.com/itm/307327480890).

I haven’t verified either seller’s current stock against my ring. Before buying, ask whether the ring uses the JRing app and check the Bluetooth details below if the seller can provide them.

## Will it work with my ring?

Mine shows up as `SMART_RING` in Bluetooth and pairs with the JRING app. It exposes service `56FF` with characteristics `33F3` and `33F4`. Those are better clues than the name alone. Mine reports firmware `003A002AV138`. I haven’t confirmed a unique retail model number. Swan targets this Bluetooth protocol and doesn’t connect to Oura hardware.

I’ve seen activity totals, 15-minute step counts, heart rate, and blood oxygen readings on my ring. Swan can also group compatible sleep records by night, keeping both sides of midnight together. I’ve received sleep blocks, but their stage labels and completeness are unverified. Treat the measurements as experimental, especially the fields labeled HRV, stress, and fatigue.

## Try it

1. Open `Orbit.xcodeproj` in Xcode. Choose the Orbit scheme and an iPhone simulator, then press **⌘R**. The simulator uses fictional readings and requires no ring.
2. For a real iPhone running iOS 17 or later, select your team for both targets under **Signing & Capabilities**. Replace `com.example.OrbitRing` with your own unique bundle ID in the project settings for both targets, keeping the widget’s `.widget` suffix. Make the same substitution in `Orbit/Background.plist`, `Widget/Info.plist` and `Widget/Shared.entitlements` so both targets share the same keychain group. Choose your iPhone and run the app.
3. Close JRING, disconnect other Bluetooth clients, and allow Bluetooth access in Swan. Wake the ring on its charger if necessary, then open **Ring → Scan for rings**.

To add the small or medium widget, long-press the Home Screen and choose **Edit → Add Widget → Swan**. The body marks the hour and the beak marks the minute. The chart follows recent pulse readings. Swan shares the widget summary through the device keychain. iOS controls when the widget refreshes.

For macOS, run `bash Tools/preview-mac.sh` for a demo or `bash Tools/package-mac.sh` to build the Bluetooth app. Use one Bluetooth client at a time.

## Explore your readings

Slide across the chart to select a day, then tap the main reading to open Trends. Choose Movement, Pulse, or Sleep to switch metrics. Sleep groups readings by night, so a Sunday bedtime and Monday wake-up stay together.

The swan shows your current local time, even when you’re looking at an earlier day. The white arc ahead of its breast marks the hour. The smaller arc at its beak marks the minute. When the two line up, the arcs move apart so you can still see both.

Movement, Pulse, and Sleep share a white chart line over the same lake reflections. Metal renders the water. Reduce Motion pauses the water, and Reduce Transparency removes it. Controls use Liquid Glass on iOS 26 and later.

## What gets saved

Swan stores readings locally per ring. **Ring → Manage readings** lets you export CSV or delete local history. Automatic tracking is on by default and requests a 30-minute heart rate schedule from compatible rings. Background sync timing depends on iOS.

**Starter data:** On iPhone, generated values fill gaps for the seven days before first launch. They contribute to chart averages, yield to real readings, and expire after 30 days. They stay out of goal progress, saved readings, and CSV exports.

## Start tinkering

- [Packet.swift](Orbit/Packet.swift) contains the Bluetooth requests and packet decoder. Start here to compare your ring’s replies.
- [Radio.swift](Orbit/Radio.swift) handles connections, automatic tracking, and sync.
- [History.swift](Orbit/History.swift) handles local storage, clock corrections, and noon-to-noon sleep windows.
- [Orbit.swift](Orbit/Orbit.swift) contains the SwiftUI views, charts, and lake reflections.
- [Components.swift](Orbit/Components.swift) defines the shared glass panels and selectors. [Colors.swift](Orbit/Colors.swift) and [Typography.swift](Orbit/Typography.swift) define the palette and type styles.

Run the packet tests from the project root with an active Xcode toolchain.

```sh
sh Tools/build Orbit/Packet.swift Tools/Test.swift -o /tmp/orbit-packets
/tmp/orbit-packets
```

To check the clock at every minute of the day and in a half-hour time zone, run this on macOS.

```sh
xcrun swiftc Orbit/Colors.swift Orbit/Components.swift Orbit/Typography.swift Tools/SwanTimeTests.swift -o /tmp/swan-clock
/tmp/swan-clock
```

For the UI tests, boot an iPhone simulator and run `bash Tools/UITests/run.sh` with the default simulator bundle identifier.

## Protocol credits

Thanks to [@saksham2001](https://github.com/saksham2001) for documenting the [JRING wire format](https://github.com/saksham2001/Smart-Ring-Protocol/blob/main/Protocol.md) and publishing the [PulseLoopiOS decoder](https://github.com/saksham2001/PulseLoopiOS/blob/main/PulseLoop/RingProtocol/RingProtocol.swift) ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)). I used these references to build Swan’s decoder and distinguish a profile write from an activity request. Swan subscribes to activity notifications and leaves the ring’s profile alone.
