# How OpenSound works

OpenSound talks to Sony headphones over the same Bluetooth control channel that Sony's phone app uses. It never touches the audio stream: macOS keeps playing sound as usual, and OpenSound only sends and reads settings.

## Components

```mermaid
flowchart TB
    subgraph app["OpenSound.app"]
        direction TB
        ui["SwiftUI views<br/>main window · Menu Bar panel"]
        model["HeadphoneModel<br/>state on the main thread"]
        bridge["WFBridge · Objective-C++<br/>one worker thread, one request at a time"]
        transport["WFTransport · IOBluetooth<br/>service lookup, RFCOMM channel"]
        protocol["WFProtocol · C++<br/>framing, checksums, parsers"]
        ui <--> model
        model -- "request" --> bridge
        bridge -- "snapshot or error" --> model
        bridge --> transport
        transport <--> protocol
    end
    headphones["Sony headphones"]
    audio["macOS Bluetooth audio<br/>AAC or SBC"]
    transport <-- "control channel (RFCOMM)" --> headphones
    audio -- "sound, not handled by OpenSound" --> headphones
```

| Layer | File | Responsibility |
|---|---|---|
| Views | `Sources/App/WFControl.swift` | Window, Menu Bar panel and `Controls` menu. Draws only from model state. |
| Model | `Sources/App/WFControl.swift` | Holds the latest device snapshot, connection state and drafts. Runs on the main thread. |
| Reconnect policy | `Sources/App/ReconnectPolicy.swift` | Pure retry timing and user intent, unit tested without Bluetooth. |
| Bridge | `Sources/Native/WFBridge.mm` | Serializes every request on one worker thread, reads capabilities, verifies writes by readback. |
| Transport | `Sources/Native/WFTransport.mm` | Finds the Sony service, opens the RFCOMM channel, sends frames, acknowledges and waits for replies. |
| Protocol | `Sources/Core/WFProtocol.cpp` | Encodes and decodes frames, and parses battery, noise, EQ and settings payloads. |

The model never waits on Bluetooth. Each request goes to the bridge's queue, and the result comes back to the main thread as a dictionary snapshot. The UI re-renders only when that snapshot actually changes.

## Connecting

```mermaid
sequenceDiagram
    actor User
    participant UI as Views
    participant M as HeadphoneModel
    participant B as WFBridge (worker)
    participant T as WFTransport
    participant H as Headphones

    User->>UI: Connect
    UI->>M: connect()
    M->>B: connectAddress
    B->>T: openAddress
    T->>H: Bluetooth link (if not already up)
    T->>H: Look up the Sony control service
    T->>H: Open RFCOMM channel
    B->>H: Protocol info
    H-->>B: Version and supported tables
    B->>H: Supported functions
    H-->>B: Function list
    Note over B: Enable only controls whose<br/>functions the device reports
    B->>H: EQ, noise control and settings capabilities
    B->>H: Battery, noise mode, EQ and setting values
    H-->>B: Current values
    B-->>M: Snapshot (main thread)
    M-->>UI: Connected, controls shown
```

Every step has a timeout. If one fails, the channel is closed and the reason is shown under the Connect button, for example when the earbuds are still in their case.

## Changing a setting

```mermaid
sequenceDiagram
    participant M as HeadphoneModel
    participant B as WFBridge
    participant H as Headphones

    M->>B: setMode / setPreset / setSetting
    B->>H: SET command
    H-->>B: ACK (frame received)
    B->>H: GET the same value
    H-->>B: Current value
    alt value matches the request
        B-->>M: Snapshot, "Updated on your headphones"
    else value differs or times out
        B-->>M: Error, UI keeps the device's real value
    end
```

An ACK only means the headphones received the frame. OpenSound reports success after reading the value back. For left and right touch controls, both sides are written together and both are read back; if the pair is rejected, the previous pair is restored.

## While connected

While the window or the Menu Bar panel is on screen, the model asks for battery, noise mode and EQ every 5 seconds; while both are hidden, every 60 seconds. Other settings are read when you connect or press Refresh Status. The model arms a single timer for the next poll or reconnect attempt, and none while there is nothing to do, and the worker thread sleeps in its run loop between requests, so an idle connection costs almost no CPU.

Each battery reading is checked for low levels. The earbuds (the lower side that is not charging), the charging case, or single-battery headphones raise one notification at 20% and another at 10%. Charging, or the level rising back past a threshold, arms that alert again.

## Automatic reconnect

```mermaid
stateDiagram-v2
    [*] --> Disconnected
    Disconnected --> Waiting: connection lost and reconnect is on
    Waiting --> Connecting: delay elapsed (2, 5, 10, 20, 30, then 60 s)
    Connecting --> Connected: success
    Connecting --> Waiting: failure, next delay
    Connected --> Waiting: link lost
    Connected --> Disconnected: user clicks Disconnect
    Waiting --> Paused: Mac sleeps
    Connected --> Paused: Mac sleeps
    Paused --> Waiting: Mac wakes
    Waiting --> Disconnected: reconnect turned off
```

Reconnect only targets the headphones you last connected. It reads their current state and never resends old noise or EQ values. A manual Disconnect stops retries until you connect again.

## Frame format

Each message on the control channel is one frame:

```mermaid
flowchart LR
    s["0x3E<br/>start"] --> t["type<br/>1 byte"] --> q["sequence<br/>1 byte"] --> l["length<br/>4 bytes"] --> p["payload<br/>command + data"] --> c["checksum<br/>sum of bytes"] --> e["0x3C<br/>end"]
```

Bytes between the markers that equal 0x3C, 0x3D or 0x3E are escaped as 0x3D followed by the byte minus 0x10. The decoder rejects frames with a bad checksum or a length over 4 KB, and the receiver acknowledges every frame but processes a retransmitted duplicate only once.

Command layouts and the evidence behind them are listed in the [protocol inventory](PROTOCOL_INVENTORY.md) and [reverse-engineering notes](REVERSE_ENGINEERING.md).
