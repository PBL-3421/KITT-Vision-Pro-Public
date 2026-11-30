# KITT Vision Pro · Project Hologram

A native visionOS fan project with a voice console, a three-pane Command Center, and an immersive garage. The three-column voice visualizer and the procedural Trans Am are built into the app. The visualizer responds to KITT's audio playback.

## Build and run

1. Install Xcode with the visionOS SDK. The app targets visionOS 2.0 or later.
2. Open `KITTVisionPro.xcodeproj` and select the **KITTVisionPro** scheme.
3. For Apple Vision Pro, pair the headset with Xcode, enable Developer Mode, then pick your own team under **Signing & Capabilities** and assign a unique bundle identifier. Select the headset and click **Run**. [Apple's device-pairing guide](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub).
4. For the simulator, run `sh Tools/build_simulator.sh` with the default bundle identifier. This adds the simulated Keychain entitlements needed for OpenClaw pairing. Install and launch the resulting app in the booted simulator. Use the headset for a native microphone test if simulator speech recognition is unavailable. The optional Mac microphone companion is described below.

On the headset, launch from Home View. Xcode, Device Hub, and the microphone companion can be closed after installation. The console and garage run locally. Live conversations require your own reachable backend.

## Connect your own OpenClaw gateway

Run [OpenClaw](https://docs.openclaw.ai/) on a computer your headset can reach. Configure your preferred model in OpenClaw. For local inference, follow the [LM Studio provider guide](https://docs.openclaw.ai/providers/lmstudio). For a hosted model, configure its provider API key in OpenClaw on the backend. The visionOS app connects to OpenClaw and has no direct model-provider API key field.

Expose the gateway on a trusted network over TLS. For example, use a private [Tailscale Serve route](https://tailscale.com/kb/1312/serve) and connect the headset to the same tailnet. Check that the gateway hostname is reachable from headset Safari before pairing.

1. Open **Connect KITT**. Enter your own **Gateway address** using `wss://`. The example below uses a reserved example hostname.
2. Set **Conversation session** to `agent:main:vision-pro` for the main agent, or change `main` to your agent ID. Use a distinct session name if you want separate history.
3. Generate a short-lived code on your OpenClaw host. Paste it into **Gateway token or OpenClaw setup code**.

   ~~~sh
   openclaw qr --limited --url wss://gateway.example.com --setup-code-only
   ~~~

4. Click **Save and connect**. If OpenClaw requests approval, run `openclaw devices list` on your host, verify the request is for your headset, and use `openclaw devices approve REQUEST_ID`. Then reconnect. See [OpenClaw pairing commands](https://docs.openclaw.ai/cli/qr).
5. Tap **Talk to KITT**, allow microphone and speech-recognition access, speak, and tap **Done speaking**. Recognized text and replies appear in Command Center. Depending on device and language support, Apple Speech may use Apple's servers for recognition.

The app requests `operator.read` and `operator.write` and saves credentials in the device Keychain. Leave the gateway credential field blank after pairing to reuse the saved device credential.

## Optional spoken replies

In **Connect KITT → KITT voice**, enter the full HTTPS streaming address for your own compatible speech service. If it uses bearer authentication, put its token in **Voice-server token**. Leave the streaming address blank to get text replies. The speech service and voice assets are supplied separately.

The app sends `POST` with `Content-Type: application/json` and a body such as `{"text":"Hello"}`. The response must be raw mono PCM, signed 16-bit little-endian at 24 kHz, with content type `audio/pcm`, `audio/raw`, or `application/octet-stream`. When configured, the app sends the voice token in the `Authorization: Bearer` header. A generic cloud TTS API may require an adapter to match this contract.

## Command Center and garage

- Ask an agent with the [OpenClaw browser tool](https://docs.openclaw.ai/tools/browser/setup) to find something and cite its sources. Replies containing source links populate the center workspace. Pinch and drag its right divider to resize it.
- The garage runs with a procedural Trans Am and animated scanner. For optional media you have permission to use, add `KITT.usdz` or `ScannerSweep.wav` to the app target's **Copy Bundle Resources** in Xcode. The model should be Y-up, front facing +Z, scaled in meters. The bundled scanner placement is tuned for the original model and may need adjustment for other files. The scanner runs silently without a local WAV.
- For an offline visualizer demo in the simulator, pass `--demo` as a launch argument.

## Optional Mac microphone companion

Build it with `sh Tools/build_mac_speech_bridge.sh`. Create a private directory with `mktemp -d`. Launch the generated `/tmp/KITT-Microphone.app` with `--bridge-directory PRIVATE_DIRECTORY`, and launch the simulator app with `--speech-bridge-directory PRIVATE_DIRECTORY`, using the same directory. Allow microphone and speech recognition access for the companion when prompted. Physical headset builds use the headset microphone.

## Assets and licensing

This is a fan project. The repository includes the Swift visualizer and procedural garage assets. Purchased models, renders derived from those models, scanner recordings, and signed binaries are excluded. No open-source license has been selected for the source.
