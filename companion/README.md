# Show your Prism presence on Discord (Windows PC)

Prism saves your status to your Cloudflare Worker. This script reads it and hands it to
the Discord desktop app, which puts it on your profile. The PC must be on with Discord open.

## One-time setup
1. In Cloudflare, paste in the new `worker.js` and deploy. Bind a KV namespace as `PRISM_KV`.
2. In the Worker's Settings > Variables and Secrets, add two secrets:
   - `COMPANION_KEY`: a long random password you make up (24+ characters).
   - `COMPANION_USER_ID`: your Discord user ID. In Discord turn on Settings > Advanced >
     Developer Mode, then right-click your name and pick Copy User ID.
3. On the PC, download `prism-companion.ps1` and `start-companion.bat` into one folder.
4. In Discord, Settings > Activity Privacy, make sure sharing your activity is on.

## Use
Double-click `start-companion.bat`, paste the key once, and leave the window open.
Sync in Prism (or run a Shortcut). Discord updates within about 15 to 60 seconds.

Buttons are only visible to other people, not to you.
