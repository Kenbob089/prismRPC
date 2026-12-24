# Prism

Custom Discord Rich Presence, set directly from an iPhone or iPad. Each person signs in
with their own Discord account. No server, computer or shared key.

## One-time setup by the app owner (Discord Developer Portal)
1. Open the application > Discord Social SDK > Getting Started, and submit the short form.
2. Open OAuth2, turn on **Public Client**, keep the redirect `prism://OAuthCallback`, and save.

## For everyone
Install the IPA, open Prism, tap Connect, then Sync Presence. Turn on activity sharing in
Discord's privacy settings.

## Stay online (optional)
Discord drops a status after 20 minutes. With **Stay online** switched on in the app, the
server in `worker/` renews it for the chosen time. It holds that user's status and Discord
access token only until then.

Deploy: in Cloudflare, open the `prism-bridge` Worker > Settings > Build > connect this
repository. Set the branch, set the root directory to `worker`, keep `npx wrangler deploy`.
The free plan allows roughly 700 people with Stay online at once.

## Limits
- Without Stay online, a status lasts 20 minutes unless Prism or a shortcut renews it.
- Presence uses Discord's headless-sessions endpoint. It is covered by the
  `sdk.social_layer_presence` permission but is not in Discord's official API docs,
  so Discord could change it.

## Sharing and icons

- **Share sheet:** the `PrismShare` extension puts Prism in the share sheet for YouTube links. It opens Prism, which sends the status. Sideloading tools need to keep the extension (it uses one extra App ID). Share extensions have no official way to open their app, so a future iOS version could break this.
- **Rounded app icons:** optional (Settings). The Worker cuts the corners with the Cloudflare Images binding (`[images]` in `worker/wrangler.toml`; free plan covers 5,000 different images a month). If it can't, the normal icon is used.
