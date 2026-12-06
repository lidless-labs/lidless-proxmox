<!-- content-guard: allow infrastructure/root-path file -->
# lidless-proxmox

<img src="https://shieldcn.dev/github/ci/lidless-labs/lidless-proxmox.svg?branch=main&workflow=ci.yml" alt="CI status">
<img src="https://shieldcn.dev/badge/license-MIT-green.svg" alt="MIT license">

## What it does

lidless-proxmox installs and configures AdGuard Home or Wazuh in a dedicated Proxmox LXC. On a new deployment, the installer marks the tool as deployed only after its functional check passes inside the container.

## Install

Run the v0.1.0 bootstrap as root on a Proxmox VE host with Bash, `curl`, `sha256sum`, and `tar`. The container uses DHCP on `vmbr0` by default. Set the storage and bridge variables below to match your host.

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/lidless-labs/lidless-proxmox/v0.1.0/bootstrap.sh)" _ adguard
```

Replace `adguard` with `wazuh` to install Wazuh. The bootstrap reads the tool name from its first argument and takes options through environment variables.

The tag-specific [bootstrap](bootstrap.sh) checks the release tarball against its published SHA-256 checksum before running [the deployment script](lib/deploy-one.sh) from the archive. The AdGuard Home installer checks its binary archive against a pinned SHA-256. The Wazuh installer checks both the installation assistant's SHA-256 and its declared version. [Pinning and the install trust model](docs/pinning.md)

```mermaid
flowchart TD
    A["Create and start LXC from manifest settings"] --> B["Run install.sh in the LXC"]
    B -->|Install fails| F["Record failed status and exit nonzero"]
    B -->|Install succeeds| C["Pull installer state and secrets to the host"]
    C --> D["Run verify.sh in the LXC"]
    D -->|Passes| E["Mark deployed and write result JSON"]
    D -->|Fails after three attempts| F
```

## Configure

| Variable | Default | Purpose |
| --- | --- | --- |
| `LL_PRESET` | `standard` | Choose CPU, RAM, and disk settings from the tool manifest. |
| `LL_BRIDGE` | `vmbr0` | Proxmox bridge for the container. |
| `LL_STORAGE` | `local-lvm` | Storage pool for the container root filesystem. |
| `LL_TEMPLATE_STORAGE` | `local` | Storage used to find or download the LXC template. |
| `LL_IP_MODE` | `dhcp` | Reserved. Deployments use DHCP. |
| `LL_SMOKE` | `0` | Set to `1` to start VMID allocation at 9000 and use the smoke hostname. |
| `LL_VMID_START` | `200` (9000 when `LL_SMOKE=1`) | First VMID to try. Keep production IDs outside the reaper band. |
| `LL_HOSTNAME` | `ll-<tool>` (`ll-smoke-<tool>` when `LL_SMOKE=1`) | Container hostname. |
| `LL_FORCE` | `0` | Set to `1` to deploy again when saved state says the tool is deployed. |
| `LL_DRY_RUN` | `0` | Set to `1` to print the container plan without creating an LXC. Preflight and template resolution still run. |
| `LL_STATE_DIR` | `/var/lib/lidless` | Deployment state directory. |
| `LL_SECRETS_DIR` | `${LL_STATE_DIR}/secrets` | Directory for generated credentials. |
| `LL_LOG_FILE` | `/var/log/lidless-install.log` | Installer log. |
| `LL_JSON_OUT` | `/root/lidless-<tool>.json` | Deployment result file. | <!-- content-guard: allow infrastructure/root-path -->
| `LL_INCLUDE_SECRETS_JSON` | `0` | Set to `1` to include plaintext credentials in the result JSON. |
| `LL_VERSION` | `v0.1.0` | Release asset version for the bootstrap. |
| `LL_REPO` | `lidless-labs/lidless-proxmox` | GitHub repository for the release assets. |

## Tools

| Installer | Version and ports | Functional check |
| --- | --- | --- |
| [`adguard`](tools/adguard/manifest.jsonc) | AdGuard Home v0.107.80. DNS 53, HTTP 80. | Resolves a DNS query and checks the web API response. |
| [`wazuh`](tools/wazuh/manifest.jsonc) | Wazuh 4.14.11 single-node. Ports 443, 1514, 1515, and 55000. | Checks that the manager, indexer, and dashboard services are active and that the dashboard and API respond. |

The [`scratch` helper](tools/scratch/scratch.sh) creates a temporary Debian LXC from a source checkout on the Proxmox host. Its options are `--label`, `--preset`, `--run`, and `--reap`.

```bash
bash tools/scratch/scratch.sh --label probe --reap --run 'uname -a'
```

## Safety

Use a trusted Proxmox host and bridge. The installer generates credentials, keeps secret files in a host directory restricted to root, and redacts credential fields in the result JSON by default. [Security model](docs/security-model.md)

The optional [smoke reaper](tools/lidless-smoke-reaper.sh) selects containers by VMID and configuration file age. Reserve its full VMID range for temporary containers.

| Variable | Default | Purpose |
| --- | --- | --- |
| `LL_REAPER_MAX_AGE_MIN` | `90` | Minimum configuration file age in minutes for reaping. |
| `LL_REAPER_BAND_LO` | `9000` | First VMID eligible for reaping. |
| `LL_REAPER_BAND_HI` | `9099` | Last VMID eligible for reaping. |
| `LL_REAPER_CONF_DIR` | `/etc/pve/lxc` | Container configuration directory used to check age. |
| `LL_REAPER_LOG` | `/var/log/lidless-smoke-reaper.log` | Reaper log. |

## Why not community-scripts/ProxmoxVE or hand-written LXC scripts?

| Approach | Post-install verification gate | Opinionated Lidless stack parity | Transparency |
| --- | --- | --- | --- |
| **lidless-proxmox** | Verifies the service actually boots and answers after install | Matches Lidless Labs security and homelab conventions | Plain auditable Bash scripts |
| `community-scripts/ProxmoxVE` | Broad catalog of 300+ apps | General-purpose community defaults | Plain Bash scripts |
| Manual `pct create` | Manual checks | Fully custom | High repeat effort |

Use `community-scripts/ProxmoxVE` when you want the widest catalog of general homelab apps. Use `lidless-proxmox` when you want repeatable Proxmox LXC installers that end with an automated functional verification gate so a broken container never looks green.

## FAQ

**Do these scripts run on the Proxmox VE host?**
Yes. Each installer creates an LXC container on your Proxmox host and verifies the installed service before exiting 0.

**Are the containers privileged or unprivileged?**
Unprivileged by default unless a specific service explicitly documents otherwise.

**Looking for a full multi-container SOC lab instead of single services?**
See [soc-stack](https://github.com/lidless-labs/soc-stack), which deploys and cross-wires Wazuh, TheHive, Cortex, MISP, Zeek, Suricata, and MCP servers in one run.

## Part of Lidless Labs

`lidless-proxmox` is maintained by [Lidless Labs](https://lidless.dev) ([GitHub](https://github.com/lidless-labs)). Related Proxmox tools:

- [soc-stack](https://github.com/lidless-labs/soc-stack) - one-command self-hosted SOC lab for Proxmox VE
- [proxmox-mcp](https://github.com/lidless-labs/proxmox-mcp) - Proxmox VE MCP server and CLI with gated writes
- [proxguard](https://github.com/lidless-labs/proxguard) - Proxmox VE CIS benchmark security auditor and remediation generator
- [watchtower](https://github.com/lidless-labs/watchtower) - self-hosted NOC dashboard for LibreNMS and Proxmox VE

## Development

From a source checkout with ShellCheck and `jq` available, initialize the pinned Bats submodules and run the checks used in [CI](.github/workflows/ci.yml). The unit tests mock Proxmox commands and run without a Proxmox host. CI also validates tool manifests.

```bash
git submodule update --init --recursive
shellcheck --severity=warning bootstrap.sh lib/*.sh tools/*.sh tools/*/*.sh
./tests/unit/run.sh
```

The repository's [pre-push hook](hooks/pre-push) scans tracked files with content-guard. See [Contributing](CONTRIBUTING.md) and [Adding a tool](docs/adding-a-tool.md) for installer and verification requirements.

[MIT license](LICENSE) · [Lidless Labs](https://lidless.dev)
