# Server Installation

* Install Rocky linux 9

* (user:root) Set timezone to UTC:
```sh
timedatectl set-timezone UTC
```

* (user:root) Install epel:
```sh
dnf install --assumeyes \
  epel-release
```

* (user:root) Base system installation:
```sh
dnf install --assumeyes --enablerepo=crb \
  openssh-server \
  gpg \
  htop \
  net-tools \
  vim \
  git \
  moreutils \
  fail2ban-all \
  fail2ban-selinux \
  dnf-automatic \
  byobu \
  rxvt-unicode-terminfo
```

* (user:root) Install docker:
```sh
dnf config-manager --add-repo https://download.docker.com/linux/centos/docker-ce.repo
dnf install --assumeyes \
  docker-ce \
  docker-ce-cli \
  containerd.io
curl \
  -L "https://github.com/docker/compose/releases/download/1.29.2/docker-compose-$(uname -s)-$(uname -m)" \
  -o /usr/local/bin/docker-compose
chmod +x /usr/local/bin/docker-compose
```

* (user:root) Enable services:
```sh
systemctl enable sshd
systemctl enable fail2ban
systemctl enable docker
systemctl enable dnf-automatic.timer
systemctl enable firewalld
```

* (user:root) Make those last two do something. Enabling them is not the same
  as configuring them, and both fail in the direction of looking fine:
```sh
# dnf-automatic downloads updates and, by default, installs none of them. The
# timer is enabled either way, so `systemctl is-enabled` says what you want to
# hear while the host quietly falls behind -- which is how the running kernel
# came to be an el9_8 build on a 9.9 system.
sed -i 's/^apply_updates = no/apply_updates = yes/' /etc/dnf/automatic.conf

# fail2ban with no jail is active, enabled, and protecting nothing. It ships
# with none. Mail is covered by netfilter-mailcow, and ssh is key-only, so this
# jail is about log noise and about `fail2ban-client status` telling the truth.
cat > /etc/fail2ban/jail.d/sshd.local <<'EOF'
[sshd]
enabled = true
backend = systemd
maxretry = 5
findtime = 10m
bantime = 1h
EOF
systemctl restart fail2ban
fail2ban-client status   # expect one jail, not zero
```
* (user:root) Reboot:
```
reboot
```

* (user:root) Activate firewall:
```sh
firewall-cmd --set-default-zone=dmz
```

* (user:root) Add service user:
```sh
adduser -G docker ente
```

* (user:root) Install ssh-key:
```sh
mkdir -p /home/ente/.ssh
cp /root/.ssh/authorized_keys /home/ente/.ssh/
chown -R ente:ente /home/ente/.ssh
chmod 400 /home/ente/.ssh/authorized_keys
```

* (user:root) Set SSH Banner:
```sh
cat >/etc/ssh/sshd_banner <<'EOF'
' ==========='
| Welcome on |
| the pond!  |
'===== .-"""-.   _.---..-;  
      :.)     ;""      \/   
__..--'\      ;-"""-.   ;._ 
`-.___.^.___.'-.____J__/-._J
EOF
sed -i -re 's|#Banner none|Banner /etc/ssh/sshd_banner|' /etc/ssh/sshd_config
```

* (user:root) Enable byobu:
```sh
byobu-enable
sudo -u ente sh -c 'byobu-enable'
```

* (user:root) Set up git:
```sh
sudo -u ente sh -c 'git config --global user.email "ducksource@duckpond.ch"'
sudo -u ente sh -c 'git config --global user.name "ente"'
```

* (user:root) Clone this repo:
```sh
sudo -u ente sh -c 'cd ~;git clone --recurse-submodules https://github.com/Enteee/duckpond.ch.git'
```

* (user:root) Reboot:
```sh
reboot
```

* (user:ente) Container Setup:
  1.  Connect to server: `ssh -L 8888:localhost:8384  ente@duckpond.ch`
  2.  Change working directory: `cd ~/duckpond.ch/_env`
  3.  Decrypt `.env`: `./up.sh --decrypt PASSWORD noop`, then
      `chmod 0600 .env .env.gpg`. It holds the database passwords, the borg
      passphrase and the api keys, and gpg writes it with whatever the umask
      allows -- 0644 on a file like that is worth a second of attention after
      every decrypt. The jekyll containers are kept away from it separately,
      by a tmpfs over _env in docker-compose.yml: they mount the repository
      for the site source and would otherwise get this too.
  4.  In .env change `VOLUME_SYNC_MOUNT` to `rw`
  5.  Start syncthing: `./up.sh dev up syncthing`
  6.  Start service: `docker exec -ti duckpondch-syncthing-1 ./start.sh`
  7.  Connect to https://localhost:8888
  8.  Setup syncthing password
  9.  Connect to sync network
  10. Wait for full sync
  11. Stop syncthing
  12. Start volume-sync: `./up.sh -v dev up volume-sync`
  13. Restore backup: `docker exec -ti duckpondch-volume-sync-1 ./restore.sh [backup-to-restore]`
  14. Stop volume-sync
  15. In .env change `VOLUME_SYNC_MOUNT` to `ro`
  16. Make DNS record for duckpond.ch point to the new server (also change reverse dns!)
  17. Create cert folder: `mkdir -p mailcow/data/assets/ssl/`
  18. Init certificates: `./up.sh --decrypt PASSWORD prod run letsencrypt`
  19. Clean build & start all containers: `docker system prune -af && ./up.sh --decrypt PASSWORD prod`

# What is exposed

Three ports face the internet, and nothing else:

| port | service | why it is public |
| --- | --- | --- |
| 80/tcp | `nginx-http` | ACME http-01, and the redirect to https |
| 443/tcp | `nginx-https` | the blog, and `/isso` |
| 25/tcp | `postfix-mailcow` | where other mail servers deliver; the MX names it |

Sending mail needs no listener at all -- postfix dials out -- so everything a
mail *client* talks to is on the tailnet with the rest. No endpoint that
accepts a password is reachable from the internet.

| port | service | reachable from |
| --- | --- | --- |
| 41641/udp | `tailscale` | internet -- wireguard, on the host's namespace |
| 465, 587 | `postfix-mailcow` | tailnet -- smtps and submission |
| 143, 993, 110, 995, 4190 | `dovecot-mailcow` | tailnet -- imap(s), pop3(s), sieve |
| 4433/tcp | `nginx-mailcow` | tailnet -- the mailcow ui and SOGo |
| 8080/tcp | `nginx-http` | tailnet -- the draft site |
| 8384/tcp | `syncthing` | tailnet -- the web ui |
| 22000/tcp | `syncthing` | tailnet -- the sync protocol |
| 3563/tcp | `nginx-mailcow` | localhost |
| 13306, 7654, 19991 | mysql, redis, doveadm | localhost |

Nothing else is published: `jekyll`, `jekyll-dev`, `isso`, `letsencrypt` and
`volume-sync` are reached over the `backbone` network or not at all.

The blog's public ports live in `docker-compose.yml` and its tailnet ones in
`docker-compose-prod.yml`, so that split is visible in the files rather than
only in the addresses. `docker-compose-dev.yml` publishes the same private
ports on `127.0.0.1`, because a dev box is not a tailnet node. Mailcow's are
all in `.env`, since its compose file is a submodule.

## Getting the addresses wrong

An unset value does not fail closed by itself. Docker reads a published port
with nothing before the colon as *every* address, so a `.env` predating these
settings -- a stale `.env.gpg`, say -- would put the private services back on
the internet while looking no different. Three things stop that:

* `docker-compose-prod.yml` writes the bind address with a `127.0.0.1` default.
* `up.sh` refuses to start a production environment when `TAILSCALE_BIND` or
  `HTTPS_BIND` is empty or a wildcard. Mailcow is a submodule whose compose
  file defaults its own bind to empty, so that check cannot live in a compose
  file.
* `up.sh` also refuses when one of the mail ports has lost its address. Those
  are written `ADDRESS:PORT` rather than as an address alone, so the mistake to
  catch is a bare port -- `993` instead of `100.64.0.1:993`.

`TAILSCALE_BIND` and `HTTPS_BIND` have to carry the same address, because a
`.env` file is not interpolated and one cannot reference the other.

## Mail clients

Clients connect to the node's **MagicDNS name**, not to `mail.duckpond.ch`:

| | |
| --- | --- |
| imap | `<node>.<tailnet>.ts.net:993`, TLS |
| submission | `<node>.<tailnet>.ts.net:587`, STARTTLS |

`mail.duckpond.ch` is deliberately untouched and still points at the public
address: it is the MX, and aiming it at a 100.64/10 address would stop inbound
mail dead. It also cannot be made to resolve to the tailnet address for tailnet
devices only -- Tailscale does not support arbitrary MagicDNS records.

That name needs its own certificate, which dehydrated cannot issue: http-01
validation wants a name the internet can reach, and a `.ts.net` name never is.
`tailscale cert` issues it over dns-01. See the Tailnet section below.

## Some consequences worth knowing

* **The mailcow ui stays on 4433**, not 443, because `nginx-https` publishes
  443 on every address -- the tailnet one included.
* **Syncthing has no vhost any more.** `syncthing.duckpond.ch` is gone from
  `nginx-https/sites-enabled/` and from `dehydrated/etc/domains.txt`; the ui is
  reached directly on 8384 over the tailnet, which wireguard already encrypts.
  A vhost on the public 443 listener would have stayed reachable from the
  internet by SNI. The DNS record itself still exists, wherever duckpond.ch is
  served from these days.
* **21027/udp is not published at all.** Syncthing's local discovery is a
  broadcast; it cannot cross a tailnet, and peers there are found by address.
* **`mprod` cannot bring up mailcow on its own** once the binds are tailnet
  addresses, because `up.sh mprod` loads only `mailcow/docker-compose.yml` and
  so has no `tailscale` service to wait for. Use `prod`, or bring the tailnet
  up first.
* **The challenges are gone.** `_env/challenges/` and its two services on 8888
  and 8889 were removed; the posts say so, and the code is still in them.
* **The `dns` service is gone too.** It had been commented out for years and
  its zone files still named an address this host stopped using, which is worse
  than having none: they read like the truth. DNS is hosted elsewhere.

# Tailnet

* (user:ente) Put the node on the tailnet:
  1. Check that the host has the tun device: `test -e /dev/net/tun || modprobe tun`,
     and make it survive a reboot -- the device node has to exist before docker
     can hand it to the container:
     `echo tun > /etc/modules-load.d/tun.conf`
  2. Leave `TS_AUTHKEY` empty and authenticate by hand in step 4. An auth key
     is minted in the Tailscale admin console under Settings -> Keys (or
     through the API; the `tailscale` CLI cannot create one), but putting it
     in `.env` means `up.sh --encrypt` writes it into `.env.gpg` and therefore
     into this repository, which is not where a credential belongs even a
     single-use one. Set it only for an unattended rebuild, and clear it after.
  3. Start it: `./up.sh --decrypt PASSWORD prod up -d tailscale`
  4. Without a key, `docker logs duckpondch-tailscale-1` prints a login URL
  5. Read the address back:
     `docker exec duckpondch-tailscale-1 tailscale --socket=/rw/tailscale/tailscaled.sock ip -4`
  6. Put that address in `.env` as `TAILSCALE_BIND`, as `HTTPS_BIND`, and as
     the address on `SMTPS_PORT`, `SUBMISSION_PORT`, `IMAP_PORT`,
     `IMAPS_PORT`, `POP_PORT`, `POPS_PORT` and `SIEVE_PORT` -- the mail ones
     are written `ADDRESS:PORT`. A `.env` file is not interpolated, so none of
     them can reference another. `SMTP_PORT` stays a bare `25`.
  7. Install postfix's extra configuration, which is **copied and not mounted**
     -- see below for why this one is different:
     `install -o root -g root -m 0644 mailcow-extra/postfix-extra.cf mailcow/data/conf/postfix/extra.cf`
  8. Re-encrypt so the server's address survives the next decrypt:
     `./up.sh --encrypt PASSWORD noop` (with `TS_AUTHKEY` empty again, if it
     was ever set)
  9. Bring the rest up: `./up.sh --decrypt PASSWORD prod`
  10. Dovecot reads its certificate when it parses its configuration, and on a
     first run it very likely starts before the tailscale container has written
     one. Check that `mailcow/data/assets/ssl/tailnet-fullchain.pem` exists and
     then restart it once:
     `./up.sh prod up -d --force-recreate dovecot-mailcow`

* (user:root) Let the private services bind the tailnet address before it
  exists:
```sh
echo "net.ipv4.ip_nonlocal_bind = 1" > /etc/sysctl.d/99-nonlocal-bind.conf
sysctl --system
```
  `depends_on: condition: service_healthy` orders `up` correctly, but docker's
  restart policies do not honour it: after a reboot the daemon restarts every
  `restart: always` container in no particular order, so `nginx-http` may reach
  for `100.x:8080` before tailscaled has created `tailscale0`. Without this the
  bind fails, the container exits, and `restart: always` retries with backoff
  until the interface appears -- it converges, but it flaps for a minute or two
  after every boot. With it the bind simply succeeds and waits for the address.
  Note the failure mode stays closed either way: a stale `TAILSCALE_BIND` binds
  an address that never appears, which is unreachable, not public.

The node's identity lives in the `tailscale-state` volume. It is not backed up:
losing it means re-authenticating and getting a new address, which then has to
be written into `.env` again.

## The mail certificate

`tailscale/start.sh` keeps a certificate for the node's MagicDNS name in
`mailcow/data/assets/ssl`, the directory mailcow already mounts into postfix
and dovecot as `/etc/ssl/mail`. It writes four files: the certificate and key,
a key+chain bundle for postfix, an sni map naming it, and the `local_name`
block dovecot includes. `tailscale cert` is also the renewal -- it reuses what
it has until expiry is near -- so a twelve-hourly call is the whole mechanism,
and the name is asked of the daemon rather than configured.

Postfix and dovecot then choose a certificate per connection by SNI, so `:25`
keeps presenting the public one to other mail servers. Check it with:

```sh
docker exec duckpondch-letsencrypt-1 sh -c \
  'openssl s_client -connect 100.x.y.z:993 -servername <node>.<tailnet>.ts.net \
   </dev/null 2>/dev/null | openssl x509 -noout -subject'
```

Two things about this are easy to get wrong:

* **`tls_server_sni_maps` is a list, not an assignment.** Mailcow sets that
  parameter itself, to an `sni.map` its postfix entrypoint maintains for mail
  domains carrying their own certificate. It is empty while there is one
  domain, which is exactly why overwriting it looks harmless.
* **Postfix's `extra.cf` is copied into mailcow's tree, not mounted over it.**
  `postfix.sh` *writes* to that file: it strips any `myhostname` line, prepends
  `myhostname = ${MAILCOW_HOSTNAME}` and only then appends the result to
  `main.cf`. A read-only mount makes those steps fail -- silently, since the
  script carries on -- and postfix falls back to the container id, so outbound
  mail HELOs as something like `0353509ef963.localdomain`. Strict receivers
  reject that, and it fails the helo identity in spf. Dovecot's `extra.conf`
  *is* mounted, because its entrypoint only greps that file.

Only dovecot needs reloading when the certificate changes; postfix consults
its texthash sni map per handshake. The reload is done by the `letsencrypt`
container rather than the tailscale one -- `reload_tailnet_cert` in
`dehydrated/etc/hook.sh`, called from `exit_hook` every pass through its loop.
That container already holds the docker socket for exactly this job, so the
tailscale container needs none, and therefore no root on the host.

`tailscaled` runs with the host's network namespace, because the whole point is
for `tailscale0` to exist on the host -- `ports:` can only bind an address that
is there. That is also why it runs with `--accept-dns=false`: accepting MagicDNS
would rewrite the server's own `/etc/resolv.conf`. The private services wait on
its healthcheck, which passes once the node has an address.

Once the tailnet is up, the public surface can be narrowed further on the host
itself -- `firewall-cmd` does not see docker's published ports, since docker
installs its own chains ahead of the firewalld zones.

# Upgrading mailcow

mailcow is a submodule, and this repository drives it in a way its own tooling
does not expect: `docker-compose.sh` merges mailcow's compose file with ours and
feeds the result `_env/.env`. **Do not run mailcow's `update.sh`.** It assumes
the standalone layout -- its own compose invocation, its own env file, and
`mailcow.conf`, none of which are used here -- and it would reconfigure the
installation around that assumption. Moving the submodule pointer and letting
`up.sh` rebuild is the equivalent operation.

* (user:root) Once per host, so that git can replace files the containers own:
```sh
setfacl -R -m u:ente:rwX -m d:u:ente:rwX _env/mailcow/data
```
  mailcow's containers write into bind-mounted directories as their own uids
  (101, 82, 100, root) and create them mode 755. Removing a file needs write
  permission on its *directory*, not on the file, so `ente` can read all of it
  and replace none of it, and `git submodule update` fails with
  `unable to unlink old '...': Permission denied`. That failure is worse than
  it looks: the submodule still ends up at the new commit, but the files it
  could not replace keep the old content, which is a mailcow running new images
  against old configuration. The `d:` entries are defaults, so files the
  containers create later inherit the access. Ownership is untouched, so the
  containers keep writing as themselves. `setfacl -b` reverses it.

  Do not reach for `git update-index --skip-worktree` instead. It silences the
  error by making git skip those files, which is exactly the half-upgrade
  described above, only silently.

* (user:ente) The upgrade itself:
  1. Check what the new release does to the parts this repository leans on --
     they are not API, and an upgrade may move them:
```sh
cd _env/mailcow && git fetch --tags
git diff --stat <old>..<new> -- \
  data/Dockerfiles/postfix/postfix.sh \
  data/conf/dovecot/dovecot.conf \
  docker-compose.yml
```
     What has to still be true afterwards: `postfix.sh` writes `extra.cf` to
     inject `myhostname`; `dovecot.conf` has `!include_try
     /etc/dovecot/extra.conf`; `sni.map` is still generated, so listing it
     beside our texthash map still makes sense; and the ten port and bind
     variables are still referenced.
  2. Look for variables the new compose expects and `.env` does not define. Most
     carry a `:-default}`, but one that does not would be substituted empty:
```sh
git show <new>:docker-compose.yml | grep -oE '\$\{[A-Z_]+[:}]' | tr -d '${:}' | sort -u
```
  3. Take a backup, and make sure it is a real one rather than a container that
     merely looks healthy:
     `docker exec duckpondch-volume-sync-1 ./backup.sh`
  4. Move the pointer and commit it:
     `git -C _env/mailcow checkout <new>` then `git add _env/mailcow`
  5. On the server: pull, `git submodule update --init --recursive`, and check
     `git -C _env/mailcow status --short` is **empty** before going on. Anything
     listed there is a file the checkout could not replace.
  6. `./up.sh -v prod up -d --build --force-recreate`

## What to check afterwards

The database needs no attention of its own. The engine is pinned by mailcow and
has stayed on `mariadb:10.11`; what changes is mailcow's own schema, which
`data/web/inc/init_db.inc.php` reconciles from the php-fpm, dovecot and watchdog
entrypoints on every start, idempotently, not as a migration anyone triggers.
Newer releases take the expected schema from a literal `DB_VERSION` in mailcow's
compose, so check it survived the merge. The thing to understand is that it is
forward-only in practice: running old images against a newer schema is not a
path mailcow supports, which is what step 3 is for.

```sh
# schema
docker exec duckpondch-php-fpm-mailcow-1 sh -c 'echo $DB_VERSION'
docker logs duckpondch-php-fpm-mailcow-1 2>&1 | grep -iE 'sql.*error|fatal'

# the integration points, in the order they have actually broken before
docker exec duckpondch-postfix-mailcow-1 postconf myhostname tls_server_sni_maps
docker exec duckpondch-dovecot-mailcow-1 head -1 /etc/dovecot/extra.conf

# the certificate each endpoint serves
for p in 993 587; do
  opt=; [ $p = 587 ] && opt='-starttls smtp'
  docker exec duckpondch-letsencrypt-1 sh -c \
    "openssl s_client -connect ${TAILSCALE_BIND}:$p $opt \
     -servername <node>.<tailnet>.ts.net </dev/null 2>/dev/null \
     | openssl x509 -noout -subject"
done

# and that nothing came back on a public port
docker ps --format '{{.Ports}}' | grep -oE '0\.0\.0\.0:[0-9-]+' | sort -u -V
```

`myhostname` is first for a reason. When it is wrong it reads as
`<container id>.localdomain`, every port binding and certificate still checks
out, and the only symptom is that strict receivers reject the mail and spf
fails on the helo identity.
