# Observable, Load-Balanced, and Self-Healing Cloud Web Infrastructure

An automated, two-node cloud web architecture built on **AWS EC2 (Ubuntu 22.04 LTS)** that combines **Layer-7 load balancing (Nginx)** with **agentless observability and event-driven self-healing (Nagios Core + SSH + Ansible)**.

The system implements a two-tier fault-tolerance model:
* **Tier 1 (Sub-Second Traffic Failover):** Nginx passive health checks and mid-request retry logic automatically route traffic around failed backend instances with **zero user-facing downtime**.
* **Tier 2 (Automated Service Self-Healing):** Nagios Core monitors backend ports and reverse-proxy processes over SSH (`check_by_ssh`) and triggers idempotent remote recovery scripts upon `HARD CRITICAL` state transitions—restoring full cluster redundancy within ~60–90 seconds without human intervention.

---

## Architecture Overview

The infrastructure separates the **Data Plane** (`app-node`) from the **Control & Observability Plane** (`monitor-node`) so monitoring and remediation remain intact even during application-layer degradation.

```text
                       INTERNET / CLIENT
                               │
                               │ HTTP :80 (North-South)
                               ▼
┌─────────────────────────────────────────────────────────────┐
│  app-node  (Public: 3.237.104.237 | Private: 172.31.13.157) │
│                                                             │
│  ┌───────────────────────────────────────────────────────┐  │
│  │  Nginx Reverse Proxy & Load Balancer (:80)            │  │
│  │  upstream app_cluster (round-robin, max_fails=2)      │  │
│  └──────────────┬─────────────────────────┬──────────────┘  │
│                 │                         │                 │
│                 ▼                         ▼                 │
│  ┌─────────────────────────┐ ┌─────────────────────────┐    │
│  │  demo-backend@8081      │ │  demo-backend@8082      │    │
│  │  127.0.0.1:8081         │ │  127.0.0.1:8082         │    │
│  │  /var/www/backend1      │ │  /var/www/backend2      │    │
│  └─────────────────────────┘ └─────────────────────────┘    │
│                                                             │
│  Recovery Script: /usr/local/bin/recover_backend.sh         │
│  Audit Log:       /var/log/nagios_backend_recover.log       │
└──────────────────────────────▲──────────────────────────────┘
                               │
                               │ SSH (check_by_ssh + Ed25519)
                               │ East-West Checks & Remediation
┌──────────────────────────────┴──────────────────────────────┐
│  monitor-node  (Public: 100.58.230.209)                     │
│                                                             │
│  Nagios Core 4.4.6 + Apache2 (/nagios4)                     │
│  • Checks: check_ssh_tcp (8081, 8082), check_http (80)      │
│  • Event Handlers: recover_ssh_backend, restart_app_service │
└─────────────────────────────────────────────────────────────┘
```

### Node Inventory

| Node | Role | Public IP | Private IP | Key Services & Ports |
| :--- | :--- | :--- | :--- | :--- |
| **`app-node`** | Reverse Proxy & App Host | `3.237.104.237` | `172.31.13.157` | Nginx (`:80`), `demo-backend@8081` (`127.0.0.1:8081`), `demo-backend@8082` (`127.0.0.1:8082`), SSH (`:22`) |
| **`monitor-node`** | Observability & Remediation | `100.58.230.209` | VPC Private IP | Nagios Core 4.4.6, Apache2 (`:80/nagios4`), SSH (`:22`) |

---

## Technology Stack

* **Cloud & OS:** AWS EC2 (`ap-south-1`), Ubuntu 22.04 LTS
* **Reverse Proxy & Load Balancer:** Nginx (`upstream app_cluster`, passive health checks, `proxy_next_upstream`)
* **Backend Services:** Python 3 `http.server` managed via `systemd` template units (`demo-backend@.service`)
* **Monitoring & Self-Healing:** Nagios Core 4.4.6, Nagios Plugins (`check_by_ssh`, `check_tcp`, `check_http`), Bash event handlers
* **Configuration Management:** Ansible (run from local WSL control node)
* **Security:** Loopback-only backend binding, dedicated Ed25519 SSH keys, scoped `NOPASSWD` sudoers rules

---

## Key Features

1. **Zero-Downtime Layer-7 Failover:** Nginx distributes incoming requests across `127.0.0.1:8081` and `127.0.0.1:8082` using round-robin scheduling with `max_fails=2`, `fail_timeout=10s`, and `proxy_next_upstream error timeout http_502 http_503 http_504`.
2. **Loopback Microservice Encapsulation:** Backend instances bind strictly to `127.0.0.1`, preventing direct external or VPC access and forcing all traffic through Nginx.
3. **Agentless Remote Monitoring:** `monitor-node` executes health checks over SSH (`check_by_ssh`) without requiring NRPE agents on `app-node`.
4. **Flap-Resistant Event Handlers:** Nagios checks run every 1 minute (`max_check_attempts 2`). Event handlers execute remediation only when a service reaches `CRITICAL` + `HARD` state, avoiding premature restarts on transient glitches.
5. **Least-Privilege Remediation & Audit Trail:** `recover_backend.sh` runs via a narrowly scoped `/etc/sudoers.d/nagios-backend-recover` rule and logs every recovery action to `/var/log/nagios_backend_recover.log`.

---

## Quick Start & Operations

### 1. Access Endpoints
* **Live Load-Balanced Website:** `http://3.237.104.237/`
* **Nagios Monitoring Dashboard:** `http://100.58.230.209/nagios4`

### 2. Start & Verify Services

```bash
# Start Nginx and backend services on app-node
ssh -i ~/.ssh/Terraform.pem ubuntu@3.237.104.237 '
sudo systemctl enable --now nginx demo-backend@8081 demo-backend@8082
systemctl is-active nginx demo-backend@8081 demo-backend@8082'

# Start Nagios4 and Apache2 on monitor-node
ssh -i ~/.ssh/Terraform.pem ubuntu@100.58.230.209 '
sudo systemctl enable --now nagios4 apache2
systemctl is-active nagios4 apache2'
```

### 3. Deploy Website Updates

```bash
scp -i ~/.ssh/Terraform.pem index.html ubuntu@3.237.104.237:/tmp/index.html && \
ssh -i ~/.ssh/Terraform.pem ubuntu@3.237.104.237 '
sudo cp /tmp/index.html /var/www/html/index.html &&
sudo cp /tmp/index.html /var/www/backend1/index.html &&
sudo cp /tmp/index.html /var/www/backend2/index.html &&
sudo rm -f /tmp/index.html'
```

---

## Chaos Testing & Validation

### Test 1: Single Backend Failure & Auto-Recovery
1. **Inject Fault (stop Backend 1):**
   ```bash
   ssh -i ~/.ssh/Terraform.pem ubuntu@3.237.104.237 'sudo systemctl stop demo-backend@8081'
   ```
2. **Verify Zero-Downtime Failover (traffic automatically routes to Backend 2):**
   ```bash
   for i in 1 2 3 4; do
     curl -s -o /dev/null -w "Request $i -> HTTP %{http_code}\n" "http://3.237.104.237/?v=$(date +%s)-$i"
   done
   ```
3. **Confirm Automated Recovery (~60–90s later via Nagios `HARD CRITICAL` event handler):**
   ```bash
   ssh -i ~/.ssh/Terraform.pem ubuntu@3.237.104.237 '
   systemctl is-active demo-backend@8081 demo-backend@8082
   sudo tail -n 5 /var/log/nagios_backend_recover.log'
   ```

### Test 2: Nginx Reverse Proxy Failure & Auto-Recovery
```bash
# Stop Nginx and allow Nagios event handler to restore it automatically
ssh -i ~/.ssh/Terraform.pem ubuntu@3.237.104.237 'sudo systemctl stop nginx'
```

---

## Configuration & Log Locations

| Node | Path | Purpose |
| :--- | :--- | :--- |
| `app-node` | `/etc/nginx/sites-available/default` | Nginx upstream load balancer & failover rules |
| `app-node` | `/etc/systemd/system/demo-backend@.service` | Parameterized systemd unit for ports `8081` & `8082` |
| `app-node` | `/usr/local/bin/recover_backend.sh` | Idempotent backend recovery script |
| `app-node` | `/etc/sudoers.d/nagios-backend-recover` | Least-privilege passwordless sudo policy |
| `app-node` | `/var/log/nagios_backend_recover.log` | Timestamped self-healing audit log |
| `monitor-node` | `/etc/nagios4/conf.d/lb-backend-commands.cfg` | SSH check and event handler command definitions |
| `monitor-node` | `/etc/nagios4/conf.d/lb-backend-services.cfg` | Nagios host and backend/Nginx service definitions |
| `monitor-node` | `/var/log/nagios4/nagios.log` | Nagios state transitions and event handler execution log |

---

## Security Controls & Future Roadmap

* **Implemented Controls:** Loopback-only backend binding (`127.0.0.1`), strict AWS Security Group port filtering, dedicated Ed25519 SSH key authentication, and command-scoped `NOPASSWD` sudoers rules.
* **Production Scaling Roadmap:** Multi-AZ AWS Application Load Balancer (ALB), Keepalived VRRP floating IP for active-passive Nginx HA, Prometheus & Grafana time-series observability, and containerized Kubernetes orchestration.