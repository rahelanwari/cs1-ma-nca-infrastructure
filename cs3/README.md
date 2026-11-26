# Case Study 3 – Innovatech HR portal

CS3 adds an HR portal on Kubernetes (k3s) that onboards and offboards
employees: a Cognito account, a role group and a managed Ubuntu workplace VM.

## Two parts

| Folder | What it is | Destroyed daily? |
|---|---|---|
| `cs3/persistent/` | Data layer: DynamoDB employees table, Cognito user pool + first HR user, ECR, budget | No – it stays, so the data survives a redeploy (FR-07) |
| `cs3/compute/` | Network, VPN, k3s, load balancer, workplaces, device policies | Yes – the costly part, destroyed every evening |

The compute reads the data layer through the Terraform remote state, so a
daily destroy of the compute never touches the data.

Other folders: `portal/api` and `portal/frontend` (the containers), `k8s`
is embedded as a template in `cs3/compute/templates/portal.yaml.tftpl`, and
`.github/workflows/cs3-*.yml` are the pipelines.

## Remote state (set up once)

Both stacks keep their state in one S3 bucket with versioning, encryption
and locking. A backend cannot create its own bucket, so make it once:

```powershell
.\cs3\scripts\create-state-bucket.ps1 -Bucket innovatech-cs3-tfstate-rahel-7x2k
```

The bucket name `innovatech-cs3-tfstate-rahel-7x2k` is a placeholder. If you
pick another name, change it in three places: `cs3/persistent/versions.tf`,
`cs3/compute/versions.tf`, and the `state_bucket` default in
`cs3/compute/variables.tf`.

`use_lockfile` needs Terraform 1.10 or newer (check with `terraform version`).
On an older version, use a DynamoDB lock table instead.

## Pipelines

| Pipeline | Start | What it does |
|---|---|---|
| CS3 Persistent | push to `cs3/persistent/` (plan) or Run workflow (apply) | the data layer |
| CS3 Compute | push to `cs3/compute/` (plan) or Run workflow (apply) | builds the daily part, waits until the portal runs, rebuilds the workplaces |
| CS3 Destroy | Run workflow, type `DESTROY` | removes the workplace VMs and the compute |
| CS3 Portal | push to `portal/` or Run workflow | test → build → push to ECR → deploy on k3s → smoke test |

## Build from zero

CS2 and CS3 use the same VPC range and the same customer gateway (fw01), so
CS2 must be destroyed first.

1. Run `create-state-bucket.ps1` once (above).
2. Run **CS3 Persistent** (Run workflow). This also creates the first HR
   account and e-mails you a temporary password.
3. Run **Destroy Infrastructure** (CS2) with `DESTROY`.
4. Run **CS3 Compute** (Run workflow). Put the two tunnel addresses from the
   summary in pfSense.
5. Run **CS3 Portal** (Run workflow) once.
6. Open the portal URL, log in with the e-mail from step 2, set a new
   password and MFA.

## Daily routine

- Morning: **CS3 Compute** → update the tunnel addresses in pfSense. The
  portal comes back by itself and every active employee gets a new workplace.
- Evening: **CS3 Destroy** with `DESTROY`.

## Monitoring

- CloudWatch dashboard `innovatech-cs3-dev-health` (link: output `dashboard_url`):
  portal requests, errors and response time, healthy k3s machines, CPU, the
  VPN tunnel state and the employee table.
- Seven alarms (status check and CPU of both k3s machines, unhealthy targets,
  portal 5xx, VPN down) e-mail me through the SNS topic
  `innovatech-cs3-dev-alerts`. The topic is in the data layer, so I confirm
  the e-mail subscription only once.
- Costs: the AWS budget in the data layer.

## Open a workplace (RDP, no open port)

```powershell
aws ssm start-session --target <workplace instance id> `
  --document-name AWS-StartPortForwardingSession `
  --parameters portNumber=3389,localPortNumber=13389
```

Then connect Remote Desktop to `localhost:13389`.

## Run the tests locally

```bash
cd portal/api
pip install -r requirements.txt pytest ruff
ruff check . && pytest -q
```

`lifecycle.py` uses the Python `crypt` module (Linux, Python 3.12). On
Windows, run the tests with Docker: `docker build --target test portal/api`.

## Note on deletion protection

The DynamoDB table and the Cognito user pool have deletion protection on, so
a wrong `terraform destroy` in `cs3/persistent` cannot wipe the data. If you
ever really want to remove the data layer, turn the protection off first.
