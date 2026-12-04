# SnapLite

SnapLite is a static GitHub Pages frontend with a Supabase backend scaffold. The yellow/black brand is retained. The committed browser code contains only a **public** Supabase anon/publishable key placeholder; do not put a service-role key, database password, TURN credential, or other secret in this repository.

## Configure Supabase

1. Create a Supabase project.
2. In **Authentication → Providers**, enable email/password and choose the email-confirmation policy you want. Set your GitHub Pages URL in the Auth URL configuration and add it to allowed redirect URLs.
3. Apply `supabase/migrations/001_initial_schema.sql` in the Supabase SQL editor or using the Supabase CLI. Review the migration for your production requirements before applying it.
4. Copy `config.example.js` to `config.js`, then set the project's URL and public anon/publishable key. `config.js` is intentionally git-ignored; never add secrets to HTML or JavaScript.
5. Ensure the `messages` table is enabled for Realtime in the Supabase dashboard. The migration attempts to add it to `supabase_realtime` where available.
6. Deploy `index.html` and `config.js` on GitHub Pages. The frontend is served over HTTPS, required for browser camera/microphone APIs.

## Current implementation boundary

The repository currently includes Supabase email/password sessions, online profiles, friend-request RPCs, conversation/message persistence, RLS policies, and realtime message inserts. This is a **starter implementation**, not the complete feature set in the requested specification. In particular, group membership management/invitations, secure object storage and media UX, delivery/read receipts, online presence, push notifications, rate limits, account deletion, admin audit/suspension workflows, incoming-call signaling, WebRTC, and TURN configuration are not implemented. The interface does not claim voice/video calls work.

The initial SQL requires a security review and integration testing before public launch. Friend acceptance/direct conversation logic should especially be verified and tightened for production. Configure privileged roles only through trusted server-side administration; never grant a role by editing frontend data. Supabase service-role access belongs in a protected Edge Function or trusted server, never in GitHub Pages.

## Test status

No Supabase project credentials or two test accounts were provided, so remote account, RLS, realtime, and cross-device behavior have not been exercised. After configuration, test with two distinct accounts and browser profiles, inspect RLS under the anon/authenticated roles, and verify that a non-member cannot query another conversation. Do not treat deployment as production-ready until those checks and the missing features above are implemented.
