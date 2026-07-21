# Multi-Cloud Kubernetes with a Single Terraform Setup

One flat Terraform codebase that provisions a managed Kubernetes cluster on
**AWS (EKS)**, **Azure (AKS)**, **GCP (GKE)**, or **DigitalOcean (DOKS)** — the
target cloud is chosen by which **Terraform workspace** you select, and each
workspace keeps its own state file.

> ℹ️ **Companion project.** This is the single-codebase variant. A per-cloud
> directory variant (one root module per cloud, so a run only loads that cloud's
> provider) lives in `../multi-cloud-setup`. See
> [Trade-offs & the provider caveat](#trade-offs--the-provider-caveat) below.

## How it works

- The **workspace name** (`aws` | `az` | `gcp` | `do`) selects the target cloud.
- [locals.tf](locals.tf) reads `terraform.workspace` into `local.cloud` and
  turns it into `is_aws` / `is_azure` / `is_gcp` / `is_do` flags (`1` or `0`).
  Selecting an unknown workspace (including the `default` one) fails the run
  immediately.
- Every resource in [eks-cluster.tf](eks-cluster.tf),
  [aks-cluster.tf](aks-cluster.tf), [gke-cluster.tf](gke-cluster.tf), and
  [do-cluster.tf](do-cluster.tf) carries a `count` gated on its flag, so only
  the selected cloud's resources are created. The other three clouds produce
  **zero** resources.
- **State is isolated per cloud by the workspace** — each lives under
  `terraform.tfstate.d/<cloud>/terraform.tfstate` automatically, no `-state`
  flag needed. There is **no remote backend** and **no modules** — everything is
  at the root.

## Layout

```
.
├── providers.tf          # required_providers + the four provider blocks
├── variables.tf          # cluster_name, k8s_version + per-cloud flat vars
├── locals.tf             # cloud (from workspace) + is_aws / is_azure / is_gcp / is_do
├── networking.tf         # AWS VPC, subnets, IGW/NAT, route tables (EKS only)
├── eks-cluster.tf        # EKS cluster, node group + IAM roles + security groups
├── aks-cluster.tf        # resource group + AKS cluster
├── gke-cluster.tf        # GKE cluster + node pool
├── do-cluster.tf         # DigitalOcean VPC + DOKS cluster + node pool
├── outputs.tf            # cluster_name, cluster_endpoint (coalesce over clouds)
├── Makefile              # make <verb> <cloud>, e.g. make apply aws
├── envs/
│   ├── aws-prod.tfvars
│   ├── az-prod.tfvars
│   ├── gcp-prod.tfvars
│   └── do-prod.tfvars
└── terraform.tfstate.d/  # gitignored, one state dir per workspace
```

## Prerequisites

- [Terraform](https://developer.hashicorp.com/terraform/downloads) **>= 1.5**
- The CLI + credentials for whichever cloud(s) you target (see below).

## Authentication setup

> ⚠️ **All four providers are configured on every run.** Because the single
> config contains resource blocks for all four clouds, Terraform configures all
> four providers regardless of the workspace — and the **azurerm** provider
> authenticates *eagerly*, so a valid Azure session (`az login` or `ARM_*`
> credentials) is required **even when you are deploying AWS, GCP, or
> DigitalOcean**. The `count` gate only suppresses *resources*, not provider
> authentication. The AWS, GCP, and DigitalOcean providers authenticate lazily
> and don't block a run for another cloud.

### AWS

```bash
aws configure          # or export AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY / AWS_SESSION_TOKEN
aws sts get-caller-identity   # verify
```

The region comes from `envs/aws-prod.tfvars` (`region`). Alternatively set
`aws_access_key` / `aws_secret_key` there; leave them blank (the default) to use
the standard AWS credential chain shown above.

### Azure

```bash
az login
az account set --subscription "<SUBSCRIPTION_ID>"
export ARM_SUBSCRIPTION_ID="<SUBSCRIPTION_ID>"   # required by the azurerm provider
```

Alternatively set `azure_subscription_id` in `envs/az-prod.tfvars`.

### GCP

```bash
gcloud auth application-default login
gcloud config set project "<PROJECT_ID>"
```

Set `gcp_project` in `envs/gcp-prod.tfvars` to the same project id.

### DigitalOcean

```bash
export DIGITALOCEAN_TOKEN="<DO_API_TOKEN>"   # or DIGITALOCEAN_ACCESS_TOKEN
```

Alternatively set `do_token` in `envs/do-prod.tfvars`. Note that DOKS uses
DigitalOcean-specific version slugs (e.g. `1.33.1-do.0`) via `do_k8s_version` —
list valid values with `doctl kubernetes options versions`.

## Usage

### With the Makefile (recommended)

The [Makefile](Makefile) selects the workspace and passes the matching var-file
for you — give the verb, then the cloud as a plain word:

```bash
make init                 # once per checkout

make plan aws             # workspace select aws + plan with aws-prod.tfvars
make apply aws            # apply (prompts for confirmation)
make apply aws AUTO=1     # apply with -auto-approve
make output aws
make destroy aws

# swap the cloud for az / gcp / do: make plan az, make apply gcp, make output do, ...
```

The pattern is always `make <verb> <cloud>` (cloud = `aws` | `az` | `gcp` | `do`):

| Command | What it does |
|---------|--------------|
| `make init` | Initialize Terraform — run once per checkout (also auto-runs on first use). |
| `make upgrade` | Re-init with `-upgrade` to pull provider/version changes. |
| `make plan <cloud>` | Select the cloud's workspace and show the plan. |
| `make apply <cloud>` | Apply (asks for confirmation). Add `AUTO=1` to skip the prompt. |
| `make destroy <cloud>` | Tear the cloud's cluster down. Add `AUTO=1` to skip the prompt. |
| `make output <cloud>` | Print the cloud's outputs. |
| `make show <cloud>` | Show the cloud's current state. |
| `make fmt` | `terraform fmt` across the tree. |
| `make validate` | Validate the configuration. |
| `make help` | List everything above. |

Under the hood these just run the raw commands below — nothing is hidden.

### Raw Terraform

Select the workspace for your target cloud (the workspace name *is* the cloud,
and picks the per-cloud state file), then pass that cloud's var-file:

```bash
terraform init                          # run once in the directory

# Create each workspace the first time (idempotent — skip once they exist):
terraform workspace new aws
terraform workspace new az
terraform workspace new gcp
terraform workspace new do

# AWS
terraform workspace select aws
terraform plan    -var-file=envs/aws-prod.tfvars
terraform apply   -var-file=envs/aws-prod.tfvars

# Azure — swap aws → az
terraform workspace select az
terraform apply   -var-file=envs/az-prod.tfvars

# GCP — swap aws → gcp
terraform workspace select gcp
terraform apply   -var-file=envs/gcp-prod.tfvars

# DigitalOcean — swap aws → do
terraform workspace select do
terraform apply   -var-file=envs/do-prod.tfvars
```

`terraform workspace show` prints the workspace you're currently in, and
`terraform workspace list` shows all of them. State for each lives under
`terraform.tfstate.d/<workspace>/terraform.tfstate`.

## ⚠️ Match the workspace to the var-file

> The workspace picks the **state** and the **cloud**; the `-var-file` picks the
> matching **inputs**. Keep them aligned — select `aws`, pass
> `envs/aws-prod.tfvars` (the Makefile does this for you).
>
> Running in the `default` workspace (or any name other than
> `aws`/`az`/`gcp`/`do`) fails fast via the guard in [locals.tf](locals.tf),
> so a bare
> `terraform apply` can't silently touch the wrong state.

## Trade-offs & the provider caveat

This single-codebase design is compact, but it has one structural cost: **every
run configures all four providers**, and azurerm authenticates eagerly (see
[Authentication setup](#authentication-setup)). So deploying AWS, GCP, or
DigitalOcean still requires a valid Azure session.

If that is a problem, use the companion **per-cloud directory** variant in
`../multi-cloud-setup`, where each cloud is its own root module and a run only
loads that cloud's provider — at the cost of dropping workspaces (each directory
has its own state) and duplicating a few common variables.
