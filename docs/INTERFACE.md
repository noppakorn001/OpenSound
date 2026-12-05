# Interface guide

OpenSound has a portrait main window and a Menu Bar panel. Both follow the Mac's light or dark appearance and accent color. The large picture is the connected model's product render; a generic headphone symbol is shown when no matching render exists.

## Before connecting

While no headphones are connected, the window shows only what is needed to connect: the paired Sony device (with a picker when several are paired), a **Connect** button with progress, and the **Automatically reconnect** switch. If connecting fails, the reason appears under the button, for example when the earbuds are still in their case. If no Sony headphones are paired, the window links to Bluetooth settings.

The **⋯** menu in the top-right corner refreshes the device list or opens Bluetooth settings.

## Sound

![Sound tab](images/sound.png)

The top of the window shows battery levels beside the product picture: left, right and case for earbuds, or one level for headphones. A bolt marks charging, and levels at or below 20% turn orange. A case level may be missing while the case is closed.

- **Ambient Sound Control:** Noise Cancelling, Ambient Sound or Off. In Ambient Sound, set the level and Focus on Voice.
- **Equalizer:** choose an advertised preset. On compatible models, adjust the five bands and Clear Bass, then click **Apply EQ**. Edits are not sent until you apply them; **Cancel** restores the device values.

A change is reported as successful only after the headphones read back the requested value.

## Settings

![Settings tab](images/settings.png)

**Connection** shows the device, the **Automatically reconnect** switch, **Refresh Status** and **Disconnect**. Automatic reconnect retries after 2, 5, 10, 20, 30 and then every 60 seconds, pauses while the Mac sleeps, and stops after a manual Disconnect until you connect again. It never resends old noise or EQ settings.

**Low battery alerts** posts a macOS notification when the earbuds or the charging case fall to 20% and again at 10% (for headphones, the single battery). Each threshold alerts once until the battery charges. macOS asks for notification permission the first time; a case level may be missing while the case is closed, and then no case alert can appear.

Further sections appear according to the device's capabilities, such as Audio, Connections, Playback, Power and System. Paired-device names stay hidden until **Show device names** is expanded. Some settings can be temporarily unavailable because of audio or call state.

### Button and touch controls

Choose the left and right actions, then click **Apply**. OpenSound sends both sides as one change, reads both back, and restores the previous pair if the headphones reject the combination. **Cancel** discards pending edits.

On the tested WF-1000XM4 (firmware 2.3.1) with the system voice assistant selected, one side must keep **Playback control**. For example, set **Left: Playback control** to use Ambient, Volume or No function on the right. Other models and configurations may differ.

## Menu Bar

![Menu Bar panel](images/menu-bar.png)

Click the headphone icon in the Menu Bar. The icon is filled while connected. The panel shows:

- battery levels and a refresh button
- noise control buttons, the ambient level and Focus on Voice
- the EQ preset
- when disconnected, each paired device with its own **Connect** button and any connection error
- **Automatically reconnect**, **Open OpenSound**, **Disconnect** and the power button, which quits OpenSound

Closing the main window keeps OpenSound running in the Menu Bar. Quitting releases the Bluetooth control session. No login item is installed.

The app's **Controls** menu in the macOS menu bar offers the same quick actions.

Screenshots were captured from the native app connected to a WF-1000XM4 in dark appearance on 2026-12-04. They contain no Bluetooth addresses or paired-device names. The app icon was supplied by the project owner; device render provenance is in [the asset notice](../Resources/Devices/NOTICE.md).
