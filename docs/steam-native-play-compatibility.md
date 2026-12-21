# Steam for macOS — original library entry

2026-12-21 · Milestone 1 · **STOP**

No documented and permitted third-party extension point identified for either A (original Play handler) or B (additional Play with Licour action on the same Windows-only title). This is a documentation finding, not proof of technical impossibility or a ban probability estimate. No client was installed or modified for this review.

| Capability | Version | Source URL | Evidence | Verdict |
|---|---|---|---|---|
| macOS distribution | 3.8.0 | [Millennium](https://github.com/SteamClientHomebrew/Millennium/releases/tag/v3.8.0) | Release API lists darwin-arm64 and darwin-x86_64 archives, published 2026-12-20. Neither proves compatibility with the installed Steam build. | Yes for archives only |
| A: original Play provider | Steamworks, public docs | [Uploading](https://partner.steamgames.com/doc/sdk/uploading) · [Platforms](https://partner.steamgames.com/doc/store/application/platforms) | Launch options are configured for the publisher's own app. No macOS third-party provider registration identified. | Not verified |
| Compatibility tool precedent | Proton | [Valve](https://partner.steamgames.com/doc/store/application/platforms/linux/proton) | Documented for Linux, not a Mac provider contract. | Not applicable |
| B: same-page action | Steamworks | [ISteamApps](https://partner.steamgames.com/doc/api/isteamapps) | No library UI extension API identified. | Not verified |
| Selected AppID, explicit external launch, reversible disable | macOS client | [Steamworks](https://partner.steamgames.com/doc/api/isteamapps) | No documented contract for these three operations on another publisher's library page. | All unknown |
| Authorization | Steam Subscriber Agreement | [Valve](https://store.steampowered.com/subscriber_agreement/?l=english) | “You agree that you will not tamper with the execution of Steam or Content and Services unless otherwise authorized by Valve.” No specific permission established. | Not verified |
| Non-Steam entry | Steam client | [Steam Support](https://help.steampowered.com/en/faqs/view/4B8B-9697-2338-40EC) | Separate shortcut, not the original entry. | Outside scope |

The R.E.P.O. laboratory launch did not exercise either UI route. Keep Licour launch separate. Reopen with a documented extension contract and applicable permission, or explore a publisher-owned launch option with the AppID owner. Require approval for B; do not substitute a duplicate shortcut. No client or account changes, no plugin deployment, no routing code at this gate.
