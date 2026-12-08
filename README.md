# Self-Hosted Gitea on AWS

A production-style, self-hosted Git platform — **Gitea + PostgreSQL + Caddy** — running on
AWS and provisioned end-to-end with **Terraform** and a **cloud-init bootstrap**. No manual
server setup, no open SSH port, no secrets in the repo.

![Terraform](https://img.shields.io/badge/Terraform-5.x-7B42BC?logo=terraform&logoColor=white)
![AWS](https://img.shields.io/badge/AWS-eu--central--1-FF9900?logo=amazonaws&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-Compose-2496ED?logo=docker&logoColor=white)
![License](https://img.shields.io/badge/license-MIT-green)

---

## Highlights

- **Infrastructure as code** — the entire VPC, network, compute and IAM layer is defined in
  Terraform and reproducible with `terraform apply`.
- **Zero-touch bootstrap** — `user_data` installs Docker, hardens the OS and brings up the
  whole stack on first boot.
- **No SSH** — administration happens through AWS SSM Session Manager over an IAM role;
  port 22 is closed.
- **Hardened by default** — IMDSv2-only metadata, encrypted EBS, fail2ban, unattended-upgrades,
  automatic HTTPS, and an AI-crawler block at the edge.
- **No committed secrets** — the database password is generated on first boot and never sits
  in the repository.

## Architecture

```
                         Internet
                            │  80/443 only
                            ▼
                    ┌───────────────┐
                    │  Elastic IP   │
                    └───────┬───────┘
                            │  VPC 10.0.0.0/16
                  ┌─────────▼──────────┐
                  │  Public subnet     │  10.0.1.0/24
                  │  ┌──────────────┐  │
                  │  │  EC2 t3.micro│  │  Ubuntu 22.04, gp3 (encrypted)
                  │  │  ┌────────┐  │  │
                  │  │  │ Caddy  │◄─┼──┼─ Let's Encrypt (auto-HTTPS)
                  │  │  ├────────┤  │  │
                  │  │  │ Gitea  │  │  │  (internal 127.0.0.1:3000)
                  │  │  ├────────┤  │  │
                  │  │  │Postgres│  │  │
                  │  │  └────────┘  │  │
                  │  └──────────────┘  │
                  └────────────────────┘
                            ▲
              SSM Session Manager (no SSH / port 22 closed)
```

## Tech stack

| Layer          | Choice                                                              |
|----------------|---------------------------------------------------------------------|
| Infrastructure | Terraform (`hashicorp/aws` ~> 5.0)                                  |
| Compute        | EC2 `t3.micro`, Ubuntu 22.04 LTS, encrypted `gp3` root volume       |
| Network        | Custom VPC, public subnet, Internet Gateway, route table            |
| Access         | AWS SSM Session Manager (no SSH), IAM role + instance profile       |
| Runtime        | Docker + Docker Compose                                             |
| App            | Gitea 1.22, PostgreSQL 16                                           |
| Reverse proxy  | Caddy 2 (automatic HTTPS via Let's Encrypt, access logging)         |
| Protection     | fail2ban, unattended-upgrades, IMDSv2-only metadata                 |

## Repository layout

```
.
├── README.md
├── LICENSE
├── .gitignore
├── terraform/                  # Infrastructure as code
│   ├── main.tf                 # Provider + default tags
│   ├── variables.tf            # Inputs (region, instance type, CIDRs, volume size)
│   ├── vpc.tf                  # VPC, IGW, public subnet, route table
│   ├── security.tf             # Security group (80/443), SSH key, IAM role for SSM
│   ├── ec2.tf                  # AMI lookup, EC2 instance, Elastic IP, IMDSv2
│   ├── outputs.tf              # Elastic IP, instance id, AZ, instance profile
│   ├── userdata.sh             # First-boot bootstrap (Docker, users, fail2ban, stack)
│   └── terraform.tfvars.example
├── docker/                     # Application stack configs
│   ├── docker-compose.yml      # Gitea + Postgres + Caddy
│   ├── Caddyfile               # Reverse proxy / TLS / AI-crawler block / access log
│   ├── .env.example            # DB credentials template
│   └── fail2ban/               # Filters + jails (login brute-force, request flood)
└── scripts/
    └── deploy.sh               # Idempotent manual deploy (for SSM re-runs)
```

## How it works

1. **Terraform** creates the VPC, public subnet, Internet Gateway, route table, security group
   (80/443 only), an encrypted `gp3` EC2 instance, an Elastic IP, and an IAM role + instance
   profile for SSM access.
2. **On first boot**, `terraform/userdata.sh` installs Docker, creates the `ssm-user`, enables
   fail2ban and unattended-upgrades, generates a random DB password, and starts the Gitea stack
   with Docker Compose.
3. **Caddy** obtains and renews a Let's Encrypt certificate automatically, redirects `www` to
   the bare domain, logs requests, and returns `403` to known AI/LLM crawlers. fail2ban reads
   that access log and bans brute-force / flood traffic.

> The `docker/` configs are the human-readable, runnable copies. They are also inlined in
> `userdata.sh` so a fresh host can bootstrap with zero external dependencies.

## Security

- **No SSH exposed** — port 22 is closed; administration is via SSM Session Manager.
- **IMDSv2 enforced** — `http_tokens = "required"`, hop limit `1`, to blunt SSRF.
- **Least-privilege network** — only 80/443 inbound from the internet.
- **Encrypted storage** — EBS root volume is `gp3` with encryption enabled.
- **Brute-force protection** — fail2ban jails watch the Caddy access log.
- **Automatic security patching** — `unattended-upgrades` runs daily.
- **No secrets in git** — the DB password is generated at boot; `.env` is gitignored.

## Getting started

Requirements: Terraform ≥ 1.5, AWS credentials that can create VPC/EC2/IAM resources, and an
SSH key pair.

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars      # then set public_key_path (and options)

terraform init
terraform plan
terraform apply

terraform output elastic_ip    # point your DNS A record here
terraform output instance_id   # target for `aws ssm start-session --target <id>`
```

The database password is generated automatically at first boot (read it from
`/home/ssm-user/gitea/.env` on the instance). No secret needs to be passed to Terraform.

### Using your own domain

The configs are set up for `example.com`. To reuse them, change the domain in
`docker/Caddyfile`, `docker/docker-compose.yml` and `terraform/userdata.sh` (the
`GITEA__server__*` and Caddy site blocks), then point DNS at the Elastic IP.

## Configuration

Key variables (`terraform/variables.tf`):

| Variable           | Default            | Description                          |
|--------------------|--------------------|--------------------------------------|
| `aws_region`       | `eu-central-1`     | AWS region                           |
| `instance_type`    | `t3.micro`         | EC2 instance size                    |
| `root_volume_size` | `30`               | Root EBS size (GB)                   |
| `vpc_cidr`         | `10.0.0.0/16`      | VPC CIDR                             |
| `subnet_cidr`      | `10.0.1.0/24`      | Public subnet CIDR                   |
| `public_key_path`  | `~/.ssh/...pub`    | SSH public key registered as key pair|

## Re-deploying just the stack

To refresh the compose files / fail2ban config without rebuilding the instance, clone the repo
on the host and run:

```bash
cp docker/.env.example docker/.env   # only if no .env exists yet; set a strong password
bash scripts/deploy.sh
```

`deploy.sh` never overwrites an existing `/home/ssm-user/gitea/.env`, so re-running it cannot
change the live DB password.

## Cost

Roughly **~$11/month** in `eu-central-1` at light load: a `t3.micro` (~$8.76) plus a 30 GB
`gp3` volume (~$2.86), plus a few cents for the Elastic IP. Deliberately right-sized to keep
the bill minimal.

## Roadmap

- [ ] Automated `gitea dump` backups to a versioned, lifecycle-managed S3 bucket
- [ ] CloudWatch alarms + dashboard
- [ ] Optional RDS backend for HA

## License

[MIT](LICENSE)
