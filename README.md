# KakiHouse

A cosy co-op fitness game for a small group of friends (the Kakis). Log workouts, steps
and personal bests to earn Bricks, then spend them on a shared pixel-art house with
Kaki's Terrace on the roof.

It runs entirely on free tiers:

- **GitHub Pages** hosts the app (this repo).
- **Supabase** handles sign-in (a shared club password, then each Kaki's own email + password), the shared database and live updates.

## Set it up (about 15 minutes, once)

### 1. Create the Supabase project

1. Sign up at [supabase.com](https://supabase.com) and create a new project (Free plan).
   Pick the region closest to most of the Kakis, e.g. Singapore.
2. Open **SQL Editor → New query** and paste in `supabase/schema.sql`.
3. At the bottom, replace `CHANGE-ME` with the club password you'll share with the Kakis.
   Only type it in Supabase; don't commit it here.
4. Click **Run**. You can run it again later; it only adds what's missing.
5. Go to **Authentication → Sign In / Providers → Email**. Keep **Email** enabled, turn
   **off** "Confirm email", and save. Joining then needs no emails at all.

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

### 4. Invite the Kakis

Send them the app link and the club password. Each Kaki:

1. Taps **Join the KakiHouse**.
2. Enters the club password, their email and a password of their own.
3. Picks a username and claims a room (first come, first served).

After that, they sign in with their email and own password on any device.
On a phone, "Add to Home Screen" makes it feel like an app.

## iPhone sync (optional)

Each Kaki's iPhone can send today's steps plus runs and gym sessions from Apple Health every night. You build the Shortcut once and share its link; nobody else builds anything.

**Build the Shortcut (host, once, about 10 minutes).** In the Shortcuts app tap **+**, name it **KakiHouse**, and add these actions in order:

1. **Text**: leave it empty. Later, in the Shortcut's settings (ⓘ), add an **Import Question** on this Text: "Paste your KakiHouse sync code". Each Kaki answers it when they add the Shortcut.
2. **Set Variable** `Code` to the Text.
3. **Find Health Samples** where Type is **Steps** and Start Date is **Today**, Group By **Day**, Limit 1. Then **Get Details of Health Samples** → **Value**. Then **Set Variable** `Steps`.
4. **Find Health Samples** where Type is **Workouts** and Start Date is **Today**.
5. **Repeat with Each** item: add a **Text** action with `Repeat Item`'s **Type**, a semicolon, its **Duration**, a semicolon, its **Start Date** (for example `Running;32 min;18 Dec 2026 at 07:00`). End Repeat.
6. **Combine Text** (Repeat Results) with **New Lines**. Then **Set Variable** `Workouts`.
7. **Get Contents of URL**: `https://joszcjnhznhzaayzwnvo.supabase.co/rest/v1/rpc/health_sync`. Method **POST**. Headers: `apikey` = the publishable key from `config.js`, and `Content-Type` = `application/json`. Request Body **JSON** with three Text fields: `token` = Code, `steps` = Steps, `workouts` = Workouts.
8. **Show Notification** with the Contents of URL (it says "Synced to the KakiHouse: … steps").

Run it once yourself (allow Health access) with your own code. Then tap **Share → Copy iCloud Link** and put that link in `config.js` as `shortcutUrl`. The app's Log tab then shows an **Add the KakiHouse Shortcut** button.

**For each Kaki.** Log tab → *iPhone: sync steps & workouts automatically* → **Get my sync code** → **Copy** → open the Shortcut link → **Add Shortcut** and paste the code → in Shortcuts, **Automation → + → Time of Day**, 9:00 PM, Daily, **Run Immediately**, choose KakiHouse.

Walks are skipped (steps already count them); runs are logged as Run, anything else as Gym. Repeats are ignored, so running it twice is harmless. A sync code is like a password for that one Kaki's sync: getting a new code turns off the old one. If the sync says "Unknown sync code", re-run `supabase/schema.sql` in the SQL Editor (it is safe to run again).

## Good to know

- **Adding someone later:** send them the link and the club password.
- **Changing the club password:** edit and run only the last statement of `schema.sql`.
  People who already joined aren't affected.
- **Forgotten password:** in Supabase, open **SQL Editor** and run
  `update auth.users set encrypted_password = extensions.crypt('their-new-password', extensions.gen_salt('bf')) where email = 'their@email.com';`
  Then tell them their new password.
- **Removing someone:** delete them under **Authentication → Users**.
- **Pausing:** free Supabase projects pause after a week without use. The
  `Keep Supabase awake` GitHub Action pings it daily once `config.js` is filled in.
- **Steps and workouts** are typed in by each Kaki: pick Run or Gym and enter the minutes.

## How it's built

- `index.html` is the whole game: pixel-art house, avatars, scoring, shop.
- `config.js` holds the Supabase URL and publishable key.
- `vendor/supabase.js` is supabase-js v2.120.0 (MIT licence, see `vendor/supabase.LICENSE`).
- `supabase/schema.sql` holds the tables, row-level security and small server functions:
  - **players:** one row per Kaki. Only you can write your own row.
  - **house:** the shared furniture, group builds and weekly challenge. Simultaneous edits
    are merged.
  - **feed:** the Kakis feed and kudos.
  - **new_sync_token / health_sync:** an iPhone sync that is switched off in the app. Unused.
  - **check_club / join_club:** check the club password. Only its hash is stored.
  - **send / give_kudos / take_inbox:** gifts, knocks and kudos Bricks go to the friend's
    inbox. Their app collects them, so nobody writes to anyone else's data.
