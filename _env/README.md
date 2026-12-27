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
  3.  Decrypt `.env`: `./up.sh --decrypt PASSWORD noop`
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

Two things face the internet: the blog and the mail server. Everything else is
published on the tailnet address and nowhere else, which is why
`TAILSCALE_BIND` in `.env` has to be right -- it defaults to `127.0.0.1` so
that a wrong or unset value leaves a service unreachable rather than public.

An *unset* value does not fail closed by itself: docker reads
`:8080:8080` with nothing before the colon as every address,
so a `.env` predating these settings -- a stale `.env.gpg`, say -- would publish
the private services rather than hide them. Two things stop that.
`docker-compose-prod.yml` writes `${TAILSCALE_BIND:-127.0.0.1}`, and `up.sh`
refuses to start a production environment when `TAILSCALE_BIND` or `HTTPS_BIND`
is empty or a wildcard. The second one exists because mailcow is a submodule:
its compose file defaults `${HTTPS_BIND}` to empty and cannot be given a
default here.

| port | service | reachable from |
| --- | --- | --- |
| 80/tcp | `nginx-http` | internet -- ACME http-01 and the redirect to https |
| 443/tcp | `nginx-https` | internet -- duckpond.ch and `/isso` |
| 25, 465, 587 | `postfix-mailcow` | internet -- smtp, smtps, submission |
| 143, 993, 110, 995, 4190 | `dovecot-mailcow` | internet -- imap(s), pop3(s), sieve |
| 41641/udp | `tailscale` | internet -- wireguard, on the host's namespace |
| 4433/tcp | `nginx-mailcow` | tailnet -- the mailcow ui and SOGo |
| 8080/tcp | `nginx-http` | tailnet -- the draft site |
| 8384/tcp | `syncthing` | tailnet -- the web ui |
| 22000/tcp | `syncthing` | tailnet -- the sync protocol |
| 3563/tcp | `nginx-mailcow` | localhost |
| 13306, 7654, 19991 | mysql, redis, doveadm | localhost |

Nothing else is published: `jekyll`, `jekyll-dev`, `isso`, `letsencrypt` and
`volume-sync` are reached over the `backbone` network or not at all.

The public ports live in `docker-compose.yml` and the tailnet ones in
`docker-compose-prod.yml`, so the split is visible in the files rather than
only in the addresses. `docker-compose-dev.yml` publishes the same private
ports on `127.0.0.1`, because a dev box is not a tailnet node.

Some consequences worth knowing:

* **The mailcow ui is not on the internet.** IMAP and SMTP still are, so mail
  clients work from anywhere; only the web ui and SOGo need the tailnet. It
  stays on 4433 rather than 443 because `nginx-https` publishes 443 on every
  address, that one included.
* **Syncthing has no vhost any more.** `syncthing.duckpond.ch` is gone from
  `nginx-https/sites-enabled/`, from `dehydrated/etc/domains.txt` and from
  `dns/zones/duckpond.ch.zone`; the ui is reached directly on 8384 over the
  tailnet, which wireguard already encrypts. A vhost on the public 443
  listener would have stayed reachable from the internet by SNI. Remove the
  DNS record wherever duckpond.ch's zone is actually served from -- the `dns`
  container has been commented out for a long time.
* **21027/udp is not published at all.** Syncthing's local discovery is a
  broadcast; it cannot cross a tailnet, and peers there are found by address.
* **`mprod` cannot bring up mailcow on its own** once `HTTPS_BIND` is a tailnet
  address, because `up.sh mprod` loads only `mailcow/docker-compose.yml` and
  therefore has no `tailscale` service to wait for. Use `prod`, or bring the
  tailnet up first.
* **The challenges are gone.** `_env/challenges/` and its two services on 8888
  and 8889 were removed; the posts say so, and the code is still in them.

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
  6. Put that address in `.env` as **both** `TAILSCALE_BIND` and `HTTPS_BIND`
     (a `.env` file is not interpolated, so one cannot reference the other)
  7. Re-encrypt so the server's address survives the next decrypt:
     `./up.sh --encrypt PASSWORD noop` (with `TS_AUTHKEY` empty again, if it
     was ever set)
  8. Bring the rest up: `./up.sh --decrypt PASSWORD prod`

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

`tailscaled` runs with the host's network namespace, because the whole point is
for `tailscale0` to exist on the host -- `ports:` can only bind an address that
is there. That is also why it runs with `--accept-dns=false`: accepting MagicDNS
would rewrite the server's own `/etc/resolv.conf`. The private services wait on
its healthcheck, which passes once the node has an address.

Once the tailnet is up, the public surface can be narrowed further on the host
itself -- `firewall-cmd` does not see docker's published ports, since docker
installs its own chains ahead of the firewalld zones.
