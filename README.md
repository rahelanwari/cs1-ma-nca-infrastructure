# CS1/CS2-MA-NCA - Innovatech infrastructure

This repo has all the code for my Case Study 1 and Case Study 2 environment
(HBO ICT, Fontys). Case Study 1 is a scalable web environment in AWS.
Case Study 2 turns it into a hybrid environment: Fontys NetLab (on-prem) is
connected to AWS with a Site-to-Site VPN, logs are collected centrally, and a
SOAR blocks attacks automatically.

Everything is built with code (Terraform, Ansible, Docker, GitHub Actions).
I don't change things by hand in the AWS console.

## What is in the environment

**AWS (eu-west-1)**
- VPC 10.0.0.0/16 with public, app and data subnets in 2 AZs, one NAT gateway
- Nginx website on ECS Fargate behind an ALB with HTTPS (2-10 tasks, auto scaling on CPU)
- Acceptance version of the website on port 8443 of the same ALB
- MariaDB on EC2 in the data subnet (RDS was blocked in the sandbox, see below)
- Grafana + Prometheus on ECS, dashboard and alert rules as code
- The SOAR: 2 tasks on ECS Fargate, found through Cloud Map (soar.innovatech.internal)
- S3 bucket for incidents, SNS for e-mail, Secrets Manager for keys and passwords
- Route 53 private zone innovatech.internal
- Site-to-Site VPN to NetLab (only the management segment 192.168.20.0/24)

**NetLab (on-prem)**
- fw01: pfSense firewall, starts the VPN tunnels
- ws01, ws02: Ubuntu workstations with Alloy (sends auth.log to Loki) and fail2ban
- mgmt01: management server with Loki (logs, 14 days), rsyslog (firewall log),
  Ansible, the GitHub runner for the Ansible pipelines and the ban script soar-ban

## How the SOAR works (SSH brute force)

1. Kali tries wrong passwords over SSH on a workstation, auth.log gets "Failed password" lines
2. Alloy sends the lines to Loki on mgmt01 (TCP 3100) with the labels job and host
3. Grafana in AWS reads Loki every minute through the VPN
4. Rule R2 fires at 5 or more failed logins from one IP in 5 minutes and sends a webhook to the SOAR
5. The SOAR looks up the alert type in soar/rules.yaml and runs the actions in order
6. block_ip: SSH to mgmt01 (the key can only run soar-ban), soar-ban uses Ansible to tell
   fail2ban on all workstations to ban the IP for 5 minutes
7. record_ban: the ban goes into MariaDB (tables bans and ban_targets)
8. notify: e-mail through SNS
9. log_incident: the whole incident as JSON in S3

IT staff can read the ban history from mgmt01 with the read-only user soar_reader.

Alert rules R1-R5: failed login, SSH brute force, port scan (firewall log),
VPN down and log source silent. Only R2 blocks, the others log and/or e-mail.

## Pipelines

Two self-hosted runners: my laptop (label Windows, everything in AWS) and
mgmt01 in NetLab (label Linux, everything with Ansible).

| Pipeline | Runner | What it does | Starts on |
|---|---|---|---|
| Deploy Infrastructure | laptop | validate, plan, apply | push to .tf files (plan), apply by hand |
| Destroy Infrastructure | laptop | removes all AWS resources | by hand, type DESTROY |
| Deploy Application | laptop | build, test, push, acceptance, approval, production | push to app/ |
| Deploy SOAR | laptop | lint + tests, build, push, rolling deploy | push to soar/, every Sunday 02:00 UTC |
| Ansible monitoring | mgmt01 | runs ansible/monitoring.yml on NetLab | push to the Ansible files, by hand |
| Updates | mgmt01 + laptop | OS updates on all servers, database through SSM | every Sunday 01:00 UTC, by hand |
| Ansible ping | mgmt01 | checks that Ansible can reach every host | by hand |

## Repo structure

```
.github/workflows/   the 7 pipelines above
app/                 Dockerfile + website (nginx)
main.tf              root module, connects the modules
providers.tf         providers + location of the state file
variables.tf         root variables
outputs.tf           outputs (URLs, tunnel IPs, database IP, ...)
modules/
  network/           VPC, subnets, NAT, route tables, security groups
  compute/           ECR, ECS, ALB, HTTPS, auto scaling, acceptance service
  database/          EC2 + MariaDB, secrets, SSM access, SOAR ban history
  monitoring/        Prometheus, Grafana, alert rules + contact point, alarms, SNS
  vpn/               CS2: Site-to-Site VPN to NetLab
  dns/               CS2: private zone innovatech.internal
  soar/              CS2: SOAR infrastructure (ECR, ECS, S3, IAM, secrets, Cloud Map)
soar/                CS2: SOAR code (app.py, engine.py, actions.py, rules.yaml) + tests
ansible/             CS2: inventory, playbooks, Alloy/Loki config, soar-ban script
docs/                CS2: build steps for the NetLab VMs and pfSense
```

## GitHub secrets

- VPN_TUNNEL1_PSK, VPN_TUNNEL2_PSK: pre-shared keys of the VPN tunnels (same in pfSense)
- SOAR_SSH_KEY: private key of the SOAR for the ban script on mgmt01

The AWS credentials are on the laptop runner, not in GitHub. Passwords for the
database users and Grafana are made by Terraform and stored in Secrets Manager.

## Building it again after a destroy

1. Deploy Infrastructure: plan, then Run workflow for the apply
2. pfSense: put the new tunnel IPs (outputs vpn_tunnel1_address / vpn_tunnel2_address)
   as remote gateway of tunnel 1 and 2, apply, check that both are established
3. Confirm the SNS subscription e-mail
4. Deploy SOAR (Run workflow), the ECR repo is empty after a destroy
5. Deploy Application (Run workflow) if you need the website
6. For the ban history from mgmt01: new database IP (output db_endpoint) and the new
   soar_reader password from Secrets Manager

Steps 2 and 6 are still manual. Next step would be to update pfSense with
Ansible after the apply, and give the database a fixed IP and password.

The NetLab VMs are not destroyed, so Ansible only has to run again when
something changes there.

## Costs

The NAT gateway, the VPN, the EC2 instance and the ECS tasks cost money even
when nothing happens. I run Destroy Infrastructure after every work session.

## Changes from the original design

- Database: designed as RDS MySQL, but CreateDBInstance was blocked by a
  Service Control Policy in the sandbox. Now MariaDB on EC2, same subnet and
  security groups as in the design.
- IT staff access to the database: added through SSM Session Manager (no SSH
  key, no open port), because the assignment asks for access by IT staff too.
- Terraform state is local on my laptop (C:/tfstate), so the laptop and the
  runner use the same state file.

## Status

- Case Study 1: done (network, compute, database, monitoring, CI/CD, testing)
- Case Study 2: done (Phase 1 design, Phase 2 build, Phase 3 testing and
  resilience, Flavor C release and data management)