# Licour — Steam installation feasibility, 2026-12-21

Decision scope: consumer-owned Windows games on Apple Silicon. No client downloads, new login, app installation or live game tests in this milestone. No changes to the native Steam application. GO-LAB means eligible for a consented manual check, not production support.

| Fonte | Data | Afirmação | Evidência | Decisão |
|---|---|---|---|---|
| [Steamworks: Uploading](https://partner.steamgames.com/doc/sdk/uploading) | 2026-12-21 | macOS build | Valve identifies `builder_osx` as the macOS SteamCMD within publisher tools. Not evidence of consumer distribution, arm64 compatibility or entitlement to install retail games. | UNKNOWN for this host |
| [SteamCMD wiki](https://developer.valvesoftware.com/wiki/SteamCMD) and [community discussion](https://steamcommunity.com/discussions/forum/2/3719440044283193087/) | 2026-12-21 | Windows target, separate destination and updates | Wiki direct read challenged; indexed discussion points to cross-platform instructions. No verified consumer guarantee for Windows payload, directory isolation or incremental game updates. Dedicated server examples do not qualify. | UNKNOWN |
| [SteamCMD wiki](https://developer.valvesoftware.com/wiki/SteamCMD) | 2026-12-21 | Steam Guard, concurrent login | No verified support for interactive consumer login coexisting with the native client. Do not copy authentication data or risk disconnecting the active user. | UNKNOWN |
| [Subscriber Agreement §4.C](https://store.steampowered.com/subscriber_agreement/) | 2026-12-21 | Unattended automation | Broad restriction on scripts, bots and other non-human-controlled interactions. No specific permission established for this workflow. This is a conservative product decision, not a ruling on all manual SteamCMD use. | STOP unattended integration |
| [Steam browser protocol](https://developer.valvesoftware.com/wiki/Steam_browser_protocol) | 2026-12-21 | `steam://install/<id>` | Indexed wiki excerpt includes syntax and an example. Not a guarantee of routing inside Wine, consent prompt or successful installation. Direct page challenged. | UNKNOWN for URI dispatch; never open globally |
| `Packages/LicourCore/Sources/LicourCore/Steam/SteamIntegrationService.swift:183` and `VDFParser.swift:319` | 2026-12-21 | Existing fallback | Selected-bottle client launch and local manifest scanning already exist. `swift test --skip-build --filter 'SteamIntegrationTests|VDFParserTests'`: 12 tests passed across two suites on existing build. No live client proof. Gatekeeper accepted Valve-signed native Steam. | GO-LAB manual UI only |

## Decision

- **SteamCMD: STOP** as an automated product provider pending documented permission, supported consumer distribution and technical evidence. Manual feasibility remains unknown. No SteamKit2 substitution.
- **Windows client: GO-LAB** only for a user-controlled installation via the official Windows Steam UI in an isolated lab bottle. Do not send an install URI or implement automatic download yet. No claim of official Wine support.
- Product candidate: Licour opens the isolated Windows client on explicit request; user selects Install there; Licour reads local manifests and checks the expected Windows executable before reporting installation. Steam owns downloads and updates. This fallback requires Windows Steam; it does not implement native macOS Steam Play.

## R.E.P.O. — read-only controls, not a fresh install

Compiled the repository's `SteamLibraryScanner` against the existing `arm64-steam` and `rosetta-steam` lab bottles. Each yielded exactly one match for AppID 3241660, state 4, build 26893562 (build read separately from ACF), 2234876521 bytes reported, internal C: library only. Both `REPO.exe` files were readable PE32+ x86-64 with identical SHA-256. No client or game launched.

Negative control: a disposable bottle with only a synthetic AppState (same ID, name, installDir, state and size), no executable, still yielded one scanner result. Treat results as inventory, never proof of launch readiness. Check the recipe executable within the selected library separately. Neither control proves acquisition, updates or runtime compatibility.

## Next gate

Obtain a user-selected licensed Windows title, storage budget and consent for an isolated test window. Check that no production library is mapped, preserve the active native session, stop on potential session conflict. Have the user handle authentication and confirmation directly. Record only provider, title AppID, build, platform, complete manifest state, expected PE presence, repeated install behavior and coexistence result. A single unchanged build cannot prove incremental updates. Launch, DRM, multiplayer and cloud saves are separate gates.
