# Whisperer

Native macOS prototype for the Discreet Meeting Copilot product definition.

## Current slice

This repository implements a native M1/M2 development slice:

- menu-bar lifecycle and a native meeting dashboard;
- floating, always-on-top teleprompter with compact/focus-friendly content;
- explicit consent, start, pause, stop, hide, and privacy-warning states;
- live microphone capture, Apple Speech transcription, and separate incoming-audio health presentation;
- optional structured Claude cue generation with the Anthropic API key stored in macOS Keychain;
- stable cue cards: new suggestions queue instead of replacing text being read;
- `Say Now`, progressive `Continue`, and `Ask Next` regions;
- dedicated Session, Transcript, and Settings workspaces;
- searchable transcripts with native copy and plain-text export;
- live session duration, capture readiness, and explicit provider/privacy states;
- a simulated customer question for product and accessibility testing.

Choose Microphone, Mac audio, or Both before confirming consent. Mac audio uses ScreenCaptureKit to receive other apps’ playback, including notifications. It requests Screen & System Audio Recording access and registers only an audio output. Apple Speech may process audio remotely. Use headphones with Both to avoid acoustic duplication. The labels indicate audio sources, not individual people.

Claude is optional. Suggest reply sends up to four recent turns (3,000 characters), the meeting name and scope to Anthropic. Automatic questions are opt-in and use Mac audio in Both mode. Export before clearing or quitting. Screen-sharing privacy, long-call continuity and AirPods handoffs are not certified.

## Requirements

- Apple Silicon or Intel Mac
- macOS 26 or newer
- Xcode 26 or newer (Swift 6.2+)

## Run

Install XcodeGen once with `brew install xcodegen`, then generate the signed app project:

```sh
xcodegen generate
open Whisperer.xcodeproj
```

Choose your development team under **Signing & Capabilities**, select the `Whisperer` scheme, and run. The Swift Package remains available for lightweight development:

```sh
swift run Whisperer
```

Run unit tests with:

```sh
swift test
```

Transcription can run without an API key. AI cues are opt-in and require a user-supplied Anthropic API key, stored in Keychain.

### Development console notes

When this Swift Package is run directly from Xcode, macOS may log App Intents
`com.apple.linkd.autoShortcut` connection warnings and a missing main bundle
identifier warning. These do not indicate an application failure. A stable bundle
identifier, entitlements, signing, and App Intents registration belong to the
proper Xcode application target created before microphone and screen-capture work.

## Next engineering milestone

Before release, test with AirPods selected as output and the built-in microphone selected as input. Verify Mac audio alone transcribes a known phrase with microphone access off. In Both mode verify overlapping local and remote speech, pause/resume, disconnect/reconnect and a two-hour call. A source failure must visibly pause the session. Confirm the overlay is hidden before sharing and review provider retention before using customer data.
