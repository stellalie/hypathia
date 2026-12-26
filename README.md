# Hypathia

A friendly meeting helper for the Mac: a live summary, a live diagram, and good questions to ask. It listens to the call and, if you want, looks at one window. First version, still being tested.

Needs macOS 15 or later.

1. Run `bash build.sh` in this folder. It builds the app and opens it.
2. In the app, open Settings and paste two keys: ElevenLabs, and either a Claude key or an Amazon Bedrock API key. They are kept in the Mac's Keychain. Never put them in a file or a chat.
3. Press Start listening. The first time, macOS asks to allow Screen & System Audio Recording. Turn it on, then quit and reopen the app.
4. Play a tech talk to test. Don't start with a real call.

What goes where: call sound to ElevenLabs, its text plus your notes to Claude, directly or through your Amazon Bedrock. If you pick a window, pictures of it go to Claude when it changes. The app saves notes on the Mac and nothing else.

After a rebuild, macOS may ask for the permission and Keychain access again, because the app is not signed with a developer account.

Code: `Sources/HypathiaCore` has the logic (tests: `swift test`), `Sources/Hypathia` the Mac parts, `web/index.html` the window. The Claude models are one line each in `ClaudeAPI.swift`.
