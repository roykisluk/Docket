# Docket

**Website: [docket.roykisluk.com](https://docket.roykisluk.com)**, with a small planner to try.

A day planner. Tasks wait in a list on the left; you drag one onto the timeline and it becomes a block of time. It runs
on the Mac, iPhone and iPad, and as a web page. You host it yourself: a small server on your own Cloudflare account keeps
your tasks, and every device syncs with it.

- **Type tasks as you think of them.** `write intro tmrw 9 30m #paper @research` is a task called "write intro",
  tomorrow at 9:00, 30 minutes, tagged and, in the apps, under the section Research if there is one. The `?` button in the apps lists all the cues.
- **Suggestions while you type**: your tags after `#`, sections and categories after `@` (on the web page categories only), day
  names, and earlier tasks that begin the same way. Tap one or press Tab; Return always adds what you typed.
- **Drag, stretch, move.** 15-minute steps; day, 3-day and week views; drop several tasks at once.
- **Sections** in the list, notes with **bold** and lists, an archive of what is done. A block that ended without being
  ticked goes back to the list the next day.
- **Your calendars behind the blocks** (Mac, iPhone, iPad). Read only.
- **Optional: each block becomes an event in an iCloud calendar**, and moving the event in Apple Calendar moves the block.
- **A widget** for the iPhone and iPad with the next block.
- **Works offline.** Changes wait on the device and are sent later.

It has one user: whoever holds the token sees and changes everything. There are no accounts and no sharing.

## What you need

- A Cloudflare account. The free plan is enough for one person.
- Node.js 22 or later.
- For the apps: a Mac with Xcode (built with 27.3; older versions not tried), [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) and
  an Apple account signed in to Xcode. A free account works, but an app on an iPhone or iPad then stops opening after 7 days
  and must be installed again (see "Free Apple account"). The Mac app has no such limit.

Without a Mac, do only the server part and use the web page.

## 1. The server

These steps were not run from start to finish on a new Cloudflare account; steps marked *untested* are the ones that touch it.
The same server code and `npm run deploy` are in daily use.

1. Get the code and its packages:
   ```
   git clone <this repository's URL> Docket
   cd Docket
   npm install
   cp wrangler.toml.example wrangler.toml
   ```
2. Sign in to Cloudflare and create the database (*untested*):
   ```
   npx wrangler login
   npx wrangler d1 create docket
   ```
   It prints a `database_id`. Put it in `wrangler.toml`, and set `TIME_ZONE` there to yours, such as `Europe/London`.
3. Create the tables (*untested*): `npx wrangler d1 execute docket --remote --file schema.sql`
4. Put the server online (*untested*): `npm run deploy`. It prints the address, `https://docket.<you>.workers.dev`.
5. Make a token, the password of your server, and give it to the server (*untested*):
   ```
   mkdir -p ~/.config/docket
   (umask 077; openssl rand -hex 32 > ~/.config/docket/token)
   npx wrangler secret put API_TOKEN < ~/.config/docket/token
   ```
6. Open the address in a browser and paste the token. On an iPhone, "Add to Home Screen" makes it look like an app.

Keep the token secret, and do not commit it. To change it, repeat step 5; every device then asks for the new one.

## 2. The apps

1. Copy the settings file and fill in its three lines (team ID, a bundle ID of your own, your server's address without
   `https://`):
   ```
   cp app/Local.example.xcconfig app/Local.xcconfig
   ```
2. Make the Xcode project and open it:
   ```
   xcodegen -s app/project.yml
   open app/Docket.xcodeproj
   ```
3. **Mac:** choose "My Mac (Mac Catalyst)" as the destination and press Run. The app reads the token from
   `~/.config/docket/token`. To keep it, copy the built `Docket.app` to `/Applications`.
4. **iPhone or iPad:** connect the device, turn on Developer Mode on it (Settings > Privacy & Security), choose it as the
   destination and press Run. The first time, trust your certificate in Settings > General > VPN & Device Management.
   The app asks for the token once: on the Mac run `pbcopy < ~/.config/docket/token`, then paste on the device.

With `DOCKET_HOST` left empty, the app runs with no server: the tasks stay on that one device, and the widget has nothing to
show. If you add a server later, they are sent to it.

### Free Apple account

`tools/reinstall.sh` builds the app again and installs it on your devices before the 7 days are over, from a background job
on the Mac. It builds the `main` branch of the repository you cloned from, so use a copy of your own. Its first lines say
how to set it up. A free account also allows at most 3 of your own apps on a device.

## 3. Calendar (optional)

There are two separate things:

- **Seeing your calendars behind the blocks** needs no setup. The app asks for calendar access; say no and that part stays off.
- **Writing each block to iCloud** is off until you turn it on. To go without it, do nothing.

To turn it on:

1. In Apple Calendar make a new iCloud calendar for the blocks, for example "Blocks".
2. At [account.apple.com](https://account.apple.com) make an app-specific password.
3. Find the calendar's address (*untested*). This prints every calendar's name and address:
   ```
   npm install --no-save tsdav
   read -r "ICLOUD_USER?Apple account e-mail: "; read -rs "ICLOUD_APP_PASSWORD?App-specific password: "; export ICLOUD_USER ICLOUD_APP_PASSWORD
   node -e "import('tsdav').then(async ({ createDAVClient }) => { const c = await createDAVClient({ serverUrl: 'https://caldav.icloud.com', credentials: { username: process.env.ICLOUD_USER, password: process.env.ICLOUD_APP_PASSWORD }, authMethod: 'Basic', defaultAccountType: 'caldav' }); for (const k of await c.fetchCalendars()) console.log(k.displayName, k.url) })"
   ```
4. Put the address in `wrangler.toml` as `BLOCKS_URL`. It holds your account number, so do not publish it.
5. Store the login on the server, then deploy:
   ```
   npx wrangler secret put ICLOUD_USER
   npx wrangler secret put ICLOUD_APP_PASSWORD
   npm run deploy
   ```

To turn it off, take `BLOCKS_URL` out of `wrangler.toml` and deploy.

## Adding tasks from a script

```
curl -H "authorization: Bearer $(cat ~/.config/docket/token)" -H 'content-type: application/json' \
  -d '{"text":"write intro tmrw 9 30m #paper @research"}' https://docket.example.com/api/quick-add
```

The same cues as in the add box. The answer is the new task.

## Working on the code

`CLAUDE.md` says how the parts fit together, how to run the tests, and what has gone wrong before. It is written for a
coding agent and reads as well for a person.

## License

MIT, see `LICENSE`.
