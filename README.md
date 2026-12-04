# SnapLite

SnapLite is a static GitHub Pages frontend with a Supabase backend scaffold. Sign-up/sign-in uses **username and password only** in the interface; no Gmail or other email address is requested.

## Username-only authentication setup

Supabase Auth's password sign-in uses an email or phone identifier. SnapLite derives a consistent internal email-shaped identifier from each username (`<username>@accounts.snaplite.invalid`); this is not a real inbox and cannot receive mail. Usernames are stored uniquely in `public.profiles`. Because no real email is collected, password reset by email is unavailable.

1. Create a Supabase project and enable Email provider/password authentication.
2. In Authentication settings, **disable email confirmations**. With the fake internal identifier, leaving confirmation on prevents password-only users from completing sign-up. Do not configure email recovery for these accounts.
3. Set the project Auth URL/allowed site URL to your GitHub Pages origin.
4. Apply `supabase/migrations/001_initial_schema.sql` in the SQL editor or using Supabase CLI.
5. Copy `config.example.js` to `config.js` and set your project URL and public anon/publishable key. Never expose a service-role key. Keep `config.js` out of Git.
6. Enable Realtime for `public.messages`, then deploy `index.html` and `config.js` to GitHub Pages.

Changing from the previous email-based login means existing accounts created with email addresses do not automatically map to their username aliases. For a fresh test database, create new accounts with username/password. For existing accounts, migrate/update identities securely through a trusted server-side process; do not expose admin credentials in browser code.

## Important limitations

This is not yet a complete production platform. Current code provides Supabase Auth, profile creation, friend request/group RPC hooks, conversation/message persistence, RLS policy scaffold, and realtime message inserts. Production validation and proper authenticated workflows remain necessary. Media storage, video/voice calling, presence, delivery/read receipts, account deletion, moderation dashboard/audit tools, rate limiting, robust group membership administration/invitations, and password recovery are not implemented. Do not claim those features work.

No Supabase project or test credentials were provided, so remote sign-up, RLS, realtime, and two-account cross-device testing have not been performed. Review and test policies and migration behavior before public launch.
