# Deployment

Production (`https://shop.rubycommunity.africa`) is deployed with **[Kamal](https://kamal-deploy.org)** to a DigitalOcean droplet it shares with rubycommunity.africa. Settings: `config/deploy.yml`.

You need Docker, SSH access to the server, `config/credentials/production.key`, `config/credentials/production_database.key` (the database password; neither is in git), and the server's address:

```bash
export DEPLOY_SERVER_IP=...
bundle exec kamal deploy     # deploys what's committed on the current branch
bundle exec kamal logs
bundle exec kamal console
bundle exec kamal rollback <version>   # versions: kamal app containers. Doesn't undo migrations
```

- **Background jobs**, M-Pesa payments included, run inside the web server (`SOLID_QUEUE_IN_PUMA`), so they need no service of their own.
- **Product photos** are in `/srv/duka/storage` on the server. Database backups don't include them.
- **Postgres** is installed on the server itself, not in a container.

The rest of this page is about the previous server, which used Capistrano, Passenger and nginx (`cap production deploy`, `config/deploy.rb`).

## Background jobs (Solid Queue) — required for M-Pesa

In production, Active Job uses the `:solid_queue` adapter with a dedicated
`duka_production_queue` database (`config/environments/production.rb`,
`config/database.yml`). Jobs enqueued by the app — the **M-Pesa STK charge**
(`Mpesa::ChargeJob`), `Mpesa::VerifyPaymentJob`, and the order confirmation
mailer — only run if a Solid Queue supervisor process is running.

Passenger has no in-process job runner (the `SOLID_QUEUE_IN_PUMA` option in
`config/puma.rb` does not apply), so the supervisor (`bin/jobs`) runs as a
**system-level systemd service** (`deploy/solid_queue.service`), running as
the `ubuntu` user.

### Symptom when it is not running

Checkout enqueues `Mpesa::ChargeJob` and redirects to the polling screen, but the
order never leaves `payment_status: "started"` and the STK prompt never reaches
the phone. `log/production.log` shows `[ActiveJob] Enqueued Mpesa::ChargeJob …`
with no matching `Performing` line. Confirm with:

```bash
sudo -iu ubuntu
cd /var/www/shop_rubycommunity_africa/current
RAILS_ENV=production bin/rails runner 'pp SolidQueue::Process.all.map { |p| [p.kind, p.last_heartbeat_at] }'
```

An empty result (or heartbeats far in the past) means no worker is running.

### One-time setup (on the app server, as root/sudo)

**Run all `bin/rails` / `bin/jobs` / `bundle` commands as the `ubuntu` user** —
it has the asdf-managed Ruby 3.4.7 the app needs. Running them as `root` picks
up the system Ruby (2.7 on this box) and fails with a `Bundler::GemfileError`
about the `windows` platform.

```bash
cp /var/www/shop_rubycommunity_africa/current/deploy/solid_queue.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now solid_queue
systemctl status solid_queue --no-pager
```

The queue/cache/cable databases must exist and be migrated (as `ubuntu`):

```bash
cd /var/www/shop_rubycommunity_africa/current
RAILS_ENV=production bin/rails db:prepare
```

Allow the deploy user (`ubuntu`) to restart the service without a password —
Capistrano runs this non-interactively:

```bash
echo 'ubuntu ALL=(root) NOPASSWD: /bin/systemctl restart solid_queue' | sudo tee /etc/sudoers.d/solid-queue
```

### On every deploy

`config/deploy.rb` runs `deploy:restart_solid_queue` (`sudo systemctl restart
solid_queue`) after `deploy:restart`, so the worker always picks up the new
release. If the sudoers entry above isn't in place, this step will fail —
restart it manually after a deploy in the meantime:
`sudo systemctl restart solid_queue`.

### Debugging

```bash
sudo journalctl -u solid_queue -f
sudo systemctl status solid_queue --no-pager
```

A crash loop that logs a `Bundler::GemfileError` mentioning `windows` means the
unit is running the wrong Ruby — check `ExecStart`/`PATH` in
`deploy/solid_queue.service` point at the asdf shims, not system Ruby.

## Product images (Active Storage, local disk)

Product photos are uploaded in Avo (Products → a product → **Product images**) and
stored with Active Storage on the app server's disk (`config.active_storage.service = :local`
in production). Resized copies (thumbnail, card, large, all WebP) are made on first view.

### One-time setup (on the app server)

1. **libvips** is needed to resize images (the `image_processing` gem uses it). Without it,
   resized images fail to load:
   ```sh
   sudo apt-get install -y libvips42
   vips --version   # check
   ```
2. **Storage is shared across releases**: `storage` is already in Capistrano's
   `linked_dirs` (`config/deploy.rb`), so uploads survive deploys. Make sure the
   folder exists and is writable by the app user: `mkdir -p <deploy_to>/shared/storage`.
3. **Back it up.** Uploaded photos live in `<deploy_to>/shared/storage`, *not* in the
   database, so database backups don't include them. Add that folder to the server's
   backups (e.g. a nightly `rsync` or DigitalOcean droplet backups).

### Moving existing photos over

Products that still use a pasted `image_url` keep showing it until they have an upload.
To download those URLs into uploads (safe to re-run; failures are listed and skipped):

```sh
bundle exec rails product_images:import_legacy
```

Once every product has uploads, the `image_url` columns can be dropped in a later release.

### Moving to S3-compatible storage later

If the app ever runs on more than one server, switch to DigitalOcean Spaces (or S3):
add `aws-sdk-s3`, a `spaces` service in `config/storage.yml` with credentials, set
`config.active_storage.service = :spaces`, and copy `shared/storage` across.
