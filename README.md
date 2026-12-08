# stack-heimdall

[Heimdall](https://heimdall.site), a start page of tiles that link to your
apps, as a stack for
[homelab-ngx](https://github.com/homelab-ngx/homelab-ngx). It runs
Heimdall 2.8.5 from its release on GitHub, served by nginx and PHP-FPM
(PHP 8.4), and keeps its tiles, users and settings in SQLite.

nixpkgs has no package for Heimdall, so `package.nix` packages it. The
release ships its PHP libraries (`vendor/`) and built assets, so the
package is the release as it is, with the folders Heimdall writes to
linked into `/var/lib/heimdall`.

## Getting started

1. Add the stack: `homelab stacks add github:homelab-ngx/stack-heimdall`,
   or Add stack on the dashboard's Stacks page.
2. Approve the grants and start the stack. The first start makes the
   database and downloads Heimdall's list of apps, so the stack needs to
   reach the internet.
3. Open `https://heimdall.<your domain>`.
4. Add a tile: Application list in the buttons at the bottom right, then
   Add. Pick the app, or leave it empty for a plain link, and enter its URL.

## Who can open it

Heimdall starts with one user, `admin`, with no password. Anyone who can
reach `https://heimdall.<your domain>` uses the page as that user, and can
add, change and delete tiles and read the API keys stored in them.

To close it, give `admin` a password: Users in the buttons at the bottom
right, then edit `admin`. Visitors then sign in first. Tick "Allow public
access to front" on the same form to show the tiles without a sign-in;
changes still need the password. You can add more users there, each with
their own tiles and an optional password.

Heimdall has no OIDC sign-in, so the stack has no OIDC variables.

## A tile with live data

For some apps, such as Sonarr or Radarr, a tile can show data from the
app's API, such as the length of its queue. Heimdall's server fetches it,
so it needs a way in from the Heimdall stack. As an example, Sonarr in a
stack installed as `downloaders`:

1. Link the two: `homelab stacks link add heimdall downloaders`, or Other
   stacks on the stack's Access page. The linked stack then answers at its
   installed name, on the ports its firewall opens.
2. Add a Sonarr tile with its own address as the URL, such as
   `https://sonarr.<your domain>`. Under Config, tick Enable, and enter
   `http://downloaders:8989` as the URL and Sonarr's API key.
3. Test, then Save. The tile shows Sonarr's missing episodes and queue.

Heimdall keeps the API key in its database as plain text, so the key is in
the backup too. A device on your network, rather than a stack, needs an
egress grant: `homelab stacks egress add heimdall <address> <port>/tcp`.

The stack sets `ALLOW_INTERNAL_REQUESTS=true`. Heimdall refuses private
addresses without it, and a linked stack answers on one. The stack can
still reach only linked stacks, egress grants, the host's routes and the
internet.

## Backup and restore

The database is backed up as a copy, `app.sqlite` in
`/var/backup/heimdall`, made with SQLite's backup command while Heimdall
runs. It holds the tiles, tags, users and settings. The live database is
left out, since a file copy of it can catch a write halfway. The data
folder adds:

- `.env`: `APP_KEY`, the key that signs sessions;
- `storage/app/public`: icons and backgrounds;
- `SupportedApps`: the app definitions Heimdall downloaded for its tiles.

To restore:

1. Stop `phpfpm-heimdall.service` on the stack's page, or
   `homelab services stop heimdall-phpfpm-heimdall`.
2. Restore both folders from your backup. Then copy
   `/var/backup/heimdall/app.sqlite` to
   `/var/lib/heimdall/database/app.sqlite`, owned by the `heimdall` user,
   and delete any `app.sqlite-wal`, `app.sqlite-shm` or
   `app.sqlite-journal` beside it.
3. Start the service.

To move in from another Heimdall, use Export under Settings there and
Import here. The tiles come across, users do not.

<!-- manifest:start -->
<!-- Made from homelab-stack.json. Change the manifest, not these lines. -->

Heimdall application dashboard and start page.

## Services

- [Heimdall](https://heimdall.site) (`phpfpm-heimdall.service`): Application dashboard and launcher.
- [nginx](https://nginx.org) (`nginx.service`)

## Grants

You approve each of these before the stack starts.

- Route: `heimdall.<your domain>` to port 8080 in the stack.

## Backup

The stack recommends these folders. None is backed up until you add it to a backup.

- Database copy: `/var/backup/heimdall` in the stack.
- Heimdall data: `/var/lib/heimdall` in the stack.
  - Without `/database/app.sqlite*`. The live database. The database copy covers it.
  - Without `/storage/framework/**`. Sessions, caches and compiled views it makes again.
  - Without `/storage/logs/**`. Logs; Heimdall logs to the journal.
  - Without `/cache/**`. Laravel's caches, made again at start.

A backup run starts `heimdall-dump.service` in the stack and waits for it before it copies.

## Health

An update is kept when all of this holds, and rolled back when it does not.

- `phpfpm-heimdall.service` is active.
- `nginx.service` is active.
- Port 8080 answers at `/up`.

Manifest version 1.1, built with nixpkgs `nixos-unstable`. Runs on [homelab-ngx](https://github.com/homelab-ngx/homelab-ngx).

<!-- manifest:end -->

## License

MIT, see [LICENSE](LICENSE). Heimdall itself is MIT too.
