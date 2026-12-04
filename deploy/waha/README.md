# Run WAHA on an Oracle Cloud Free Tier VM

This runs the WhatsApp (WAHA) gateway on a free, always-on VM with HTTPS, and links it to the
AquaProof backend already deployed on Render. The backend only accepts a remote WAHA over HTTPS,
so Caddy provides an automatic Let's Encrypt certificate for a free DuckDNS domain.

Files here: `docker-compose.yml` (WAHA + Caddy), `Caddyfile`, `.env.example`.

## 1. Create the VM (Oracle Cloud)

1. Sign up at <https://www.oracle.com/cloud/free/> (card needed for verification; the Ampere A1
   instances are free forever).
2. **Compute → Instances → Create instance**:
   - Shape: **Ampere A1 (ARM)** — e.g. 1 OCPU / 6 GB RAM is plenty (the default WEBJS engine runs a
     headless Chromium). The AMD micro shape (1 GB) is too small unless you switch to the NOWEB
     engine (uncomment `WHATSAPP_DEFAULT_ENGINE: NOWEB` in `docker-compose.yml`).
   - Image: **Canonical Ubuntu 22.04**.
   - Add your SSH public key, and **assign a public IPv4 address**.
3. Note the instance's **public IP**.

## 2. Open the firewall

**Oracle security list:** Networking → your VCN → the subnet's **Security List → Add Ingress Rules**:
source `0.0.0.0/0`, TCP, destination ports **80** and **443**.

**On the VM** (Oracle Ubuntu images also block with iptables):

```sh
sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 80 -j ACCEPT
sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 443 -j ACCEPT
sudo netfilter-persistent save
```

## 3. Point a free domain at the VM

1. Go to <https://www.duckdns.org>, sign in, create a subdomain (e.g. `my-waha`).
2. Set its IP to the VM's public IP. `my-waha.duckdns.org` now resolves to your VM.

## 4. Install Docker and start WAHA

SSH in (`ssh ubuntu@<public-ip>`), then:

```sh
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker ubuntu && newgrp docker

# Copy this deploy/waha folder to the VM (scp, git clone, or paste the three files), then:
cd waha
cp .env.example .env
# Generate two secrets:
openssl rand -hex 24   # use for WAHA_API_KEY
openssl rand -hex 24   # use for WHATSAPP_HOOK_HMAC_KEY
nano .env              # fill WAHA_DOMAIN, WAHA_API_KEY, WAHA_DASHBOARD_PASSWORD,
                       # WHATSAPP_HOOK_HMAC_KEY, and confirm WHATSAPP_HOOK_URL

docker compose up -d
docker compose logs -f caddy   # watch it obtain the TLS certificate, then Ctrl-C
```

Verify HTTPS works: open `https://my-waha.duckdns.org/dashboard` (log in with the dashboard
user/password). A valid padlock means Caddy got the certificate.

## 5. Link the backend (Render)

In Render → **aquaproof-api → Environment**, set:

| Key | Value |
| --- | --- |
| `WAHA_BASE_URL` | `https://my-waha.duckdns.org` |
| `WAHA_API_KEY` | same value as the VM's `WAHA_API_KEY` |
| `WAHA_WEBHOOK_SECRET` | same value as the VM's `WHATSAPP_HOOK_HMAC_KEY` |
| `WAHA_SESSION` | `default` |
| `ASSISTANT_ENABLED` | `1` |
| `AQUAPROOF_BACKGROUND_WHATSAPP` | `1` |

Save (the backend redeploys). `WAHA_WEBHOOK_SECRET` must differ from both `WAHA_API_KEY` and
`ASSISTANT_REPLY_SECRET`, or the backend ignores the WAHA config.

## 6. Pair the phone

Open the WAHA dashboard (`https://my-waha.duckdns.org/dashboard`) and start the `default` session,
or use the AquaProof **Settings** page, then scan the QR with WhatsApp. Once the session is
`WORKING`, the backend sends and receives automatically. The pairing is stored in the
`waha-sessions` volume, so it survives restarts.

## Maintenance

- Update: `docker compose pull && docker compose up -d`.
- Logs: `docker compose logs -f waha`.
- The DuckDNS IP is static for a running instance; if you stop/replace the VM, update DuckDNS.
