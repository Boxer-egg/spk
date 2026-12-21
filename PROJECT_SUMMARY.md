# Project Memory: Spk (macOS Voice Input App)

## Overview
**Spk** is a professional-grade macOS menu bar application that provides real-time voice transcription with AI-powered refinement. It is built for macOS 14.0+.

## Tech Stack
- **Language:** Swift 5.9
- **UI Frameworks:** SwiftUI (HUD and Settings), AppKit (Lifecycle and Panels).
- **Core Frameworks:** 
  - `Speech`: For on-device real-time transcription.
  - `AVFoundation`: For audio input and volume monitoring.
  - `CoreGraphics`: For global shortcut detection via `CGEventTap`.
  - `Combine`: For reactive state synchronization.

## Architecture
- **App/AppDelegate.swift:** Entry point and coordinator. Manages the menu bar and windows.
- **Coordinator/RecordingCoordinator.swift:** Dictation state machine (`idle / recording / transcribing / inserting`). Owns the press → transcribe → clean → insert flow; all system dependencies are protocols (`SpeechSession`, `HUDControlling`, `TextInjecting`, `HistoryStoring`) so it is unit-tested with fakes.
- **Managers:**
  - `SettingsManager`: Centralized `ObservableObject` for all persistent settings.
  - `KeyboardManager`: Global `CGEventTap` listener for trigger keys (Fn, Ctrl, Option) and Escape (observed without swallowing it for two-step discard).
  - `SpeechManager`: Manages `AVAudioEngine` and `SpeechRecognitionProvider`s, and feeds live audio to `AudioSpectrum`.
  - `AudioBufferRelay`: Holds audio captured before the speech provider attaches, then flushes it (keeps the first word).
  - `AppleSpeechProvider` / `SpeechSegmentAccumulator`: On-device `SFSpeechRecognizer` that commits each utterance at pause boundaries and immediately continues with a fresh task, preserving earlier speech.
  - `ClipboardManager`: Clipboard-safe text insertion — four-event ⌘V, target app activation, modifier wait, Secure Input detection.
  - `FillerRemoval` / `DictionaryCorrection` / `TranscriptCleanup`: Deterministic, on-device clean-up before LLM refinement.
  - `LLMManager`: Handles OpenAI-compatible API calls for text refinement.
- **Models/HUDViewModel.swift:** Reactive state for the floating HUD.
- **UI Components:**
  - `HUDPanel`: Transparent `NSPanel` for the floating UI.
  - `HUDView`: Dynamic, multiline-capable capsule with status indicators.
  - `HUDController`: Adapter implementing `HUDControlling` for the coordinator.
  - `SettingsView`: 4-tab configuration interface (General, API, Prompt, Shortcuts).

## Key Features & Logic
- **Shortcuts:** Supports single-key triggers (Fn, Left Ctrl, Left Option, Right Option).
- **Interaction Modes:** Toggle between "Hold to Speak" and "Click to Toggle".
- **AI Refinement:** Optional LLM processing with customizable System Prompts.
- **Real-time Sync:** Bidirectional state synchronization between Settings and Menu Bar.

## Build & Release
- **Build System:** SPM + Makefile.
- **Packaging:** `make` generates a signed `Spk.app` bundle with necessary entitlements for Sandbox/Permissions.
- **Security:** No hardcoded secrets. All sensitive data is stored in local `UserDefaults`.

## Project History
- **Initial:** Project prototype (renamed to "Spk").
- **Batch 2-3:** Added multi-line HUD, waveform animations, and tabbed settings.
- **Batch 4 (Final):** Simplified shortcuts, refined HUD status area, and implemented full state synchronization.
