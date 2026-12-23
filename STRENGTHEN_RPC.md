# Making Prism's presence show on Discord

**Path A is now built: see `companion/README.md`.** It uses the `/presence/companion` route already in `worker.js`.

Without a publisher the chain is: Shortcuts / Prism -> Cloudflare Worker (stored). Nothing publishes
the stored record to Discord, so your profile does not change. You need a publisher.

## Path A (recommended first): a companion on your Windows PC
Works with Discord's local Rich Presence connection. No SDK, no iOS changes.
Limit: the PC must be on with the Discord desktop app running, signed in to your account.

1. Bind `PRISM_KV` to the Worker.
2. Give the companion its own read access. It cannot use the phone's token.
   Add two Worker secrets: `COMPANION_KEY` (long random string) and `COMPANION_USER_ID`
   (your Discord user ID). Add a `GET /presence/companion` route that checks the key and
   returns that user's record.
3. Run a small script that asks that route every 15 seconds and, when `updatedAt`
   changes, sends `SET_ACTIVITY` to Discord over the local IPC pipe using client ID
   1585052465496195116. Do not send updates more often than every 15 seconds.
4. Map the fields: activityType -> type (Playing 0, Listening 2, Watching 3, Competing 5),
   details, state, startTimestamp/endTimestamp -> timestamps,
   largeImage/smallImage and tooltips -> assets, partyCurrent/partyMax -> party.size,
   buttons -> buttons (only other people see your buttons).
5. Start it with Windows (Task Scheduler, "At log on").

KV can take up to about a minute to show a new value elsewhere, so expect a short delay.
The free KV plan also limits daily writes (1,000 at the time of writing).

## Path B: Discord Social SDK inside the iOS app (phone only, no PC)
Discord's docs say iOS needs account linking before it can publish presence.

1. In the Developer Portal, enable the Social SDK for the app.
2. Add redirect `discord-1585052465496195116:/authorize/callback` and that URL scheme
   to Info.plist. Use scopes `openid sdk.social_layer_presence`.
3. Download the iOS SDK from the portal. It is too big to commit from a phone's web
   upload, but may fit as a GitHub Release asset (private repo) that the build downloads.
4. Link the .xcframework in the project, add a small Objective-C++/Swift wrapper,
   authenticate, call Connect, then UpdateRichPresence.
5. Test background behaviour early. iOS suspends apps, so presence set from a Shortcuts
   automation may not stay up. This is the main unknown, and I have not tested it.

## Not recommended
- User tokens / self-bots: against Discord's Terms and can get the account banned.
- Headless sessions API: needs the `activities.write` scope. I could not confirm that
  an ordinary app can get it, so do not build on it.

## Reliability fixes worth doing either way
- Discord access tokens expire (about 7 days). After that, syncs fail until you
  reconnect. Fix: have the Worker return the refresh token and add `/auth/refresh`.
- Add rate limiting to the Worker if others will use your bridge.

## Sources
- https://docs.discord.com/developers/discord-social-sdk/development-guides/setting-rich-presence
- https://docs.discord.com/developers/discord-social-sdk/core-concepts/mobile
- https://docs.discord.food/resources/presence
