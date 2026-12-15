# Clubhouse

A cosy co-op fitness game for a small group of friends (the Kakis). Log workouts, steps
and personal bests to earn Bricks, then spend them on a shared pixel-art house with
Kaki's Terrace on the roof.

It runs entirely on free tiers:

- **GitHub Pages** hosts the app (this repo).
- **Supabase** handles sign-in (emailed magic links), the shared database and live updates.

## Set it up (about 15 minutes, once)

### 1. Create the Supabase project

1. Sign up at [supabase.com](https://supabase.com) and create a new project (Free plan).
   Pick the region closest to most of the Kakis, e.g. Singapore.
2. Open **SQL Editor → New query**. Paste in `supabase/schema.sql`.
3. At the bottom of that file, replace the five example emails with the real ones.
4. Click **Run**. You can run it again later; it only adds what's missing.

### 2. Connect the app to it

1. In Supabase, open **Project Settings → API Keys** (or **Data API**). Copy:
   - the **Project URL**, like `https://abcdefghijkl.supabase.co`
   - the **publishable key** (`sb_publishable_…`) or the legacy **anon** key
2. Put both in `config.js` and commit. They are safe to publish: the database rules
   (row-level security) only let listed Kakis read or change anything.
   Never put the **secret** / **service_role** key anywhere in this repo.

### 3. Turn on GitHub Pages

1. In this repo: **Settings → Pages → Build and deployment → Deploy from a branch**,
   branch `main`, folder `/ (root)`. Save.
2. After a minute the app is live at `https://<your-github-name>.github.io/<repo-name>/`.

### 4. Tell Supabase where the app lives

In Supabase, open **Authentication → URL Configuration**:

- **Site URL:** your Pages address from step 3
- **Redirect URLs:** add the same address

Without this, the sign-in links in emails point to the wrong place.

### 5. Invite the Kakis

Send them the Pages link. Each Kaki:

1. Enters their email.
2. Taps the sign-in link from their inbox, on the same device.
3. Picks a username and claims a room (first come, first served).

On a phone, "Add to Home Screen" makes it feel like an app.

## Good to know

- **Adding someone later:** in Supabase SQL Editor run
  `insert into members (email) values ('new@example.com');`
- **Sign-in email limit:** Supabase's built-in email sender allows only a few emails per
  hour. That's fine for five people who stay signed in. If you hit the limit, wait an
  hour, or add your own SMTP (e.g. a free Resend or Brevo account) under
  **Authentication → Emails → SMTP Settings**.
- **Pausing:** free Supabase projects pause after a week without use. The
  `Keep Supabase awake` GitHub Action pings it daily once `config.js` is filled in.
- **Steps and workouts** are entered by hand for now. Automatic sync from Strava and
  Apple Health (via an iOS Shortcut) is a planned follow-up. It needs a Supabase Edge
  Function to hold the Strava secret.

## How it's built

- `index.html` is the whole game: pixel-art house, avatars, scoring, shop.
- `config.js` holds the Supabase URL and publishable key.
- `vendor/supabase.js` is supabase-js v2.120.0 (MIT licence, see `vendor/supabase.LICENSE`).
- `supabase/schema.sql` holds the tables, row-level security and small server functions:
  - **players:** one row per Kaki. Only you can write your own row.
  - **house:** the shared furniture, group builds and weekly challenge. Simultaneous edits
    are merged.
  - **feed:** the Kakis feed and kudos.
  - **send / give_kudos / take_inbox:** gifts, knocks and kudos Bricks go to the friend's
    inbox. Their app collects them, so nobody writes to anyone else's data.
