# Prism

Custom Discord Rich Presence, set directly from an iPhone or iPad. Each person signs in
with their own Discord account. No server, computer or shared key.

## One-time setup by the app owner (Discord Developer Portal)
1. Open the application > Discord Social SDK > Getting Started, and submit the short form.
2. Open OAuth2, turn on **Public Client**, keep the redirect `prism://OAuthCallback`, and save.

## For everyone
Install the IPA, open Prism, tap Connect, then Sync Presence. Turn on activity sharing in
Discord's privacy settings.

## Limits
- Discord drops a presence after 20 minutes unless it is renewed (open Prism, or run the
  "Keep Prism Presence Alive" shortcut).
- Presence uses Discord's headless-sessions endpoint. It is covered by the
  `sdk.social_layer_presence` permission but is not in Discord's official API docs,
  so Discord could change it.
