# buildbench terraform module

Provisions the S3 bucket, IAM role, and instance profile that `buildbench run` needs.

The self-terminate IAM permission is scoped by tag: instances launched by buildbench carry `managed-by=buildbench`, and the policy only allows `ec2:TerminateInstances` on resources with that tag. That stops a misconfigured build script from terminating unrelated workload.

## Usage

```hcl
module "buildbench" {
  source = "github.com/fizz/buildbench//terraform"

  name                   = "buildbench"
  results_retention_days = 30
  tags                   = { project = "platform-perf" }
}

output "buildbench_bucket" { value = module.buildbench.bucket }
```

Then run benchmarks:

```bash
buildbench run \
  --instance-type r6g.xlarge \
  --script ./build.sh \
  --bucket $(terraform output -raw buildbench_bucket)
```

## Inputs

| Name | Description | Type | Default |
|------|-------------|------|---------|
| `name` | Resource name prefix (bucket, role, profile). | `string` | `"buildbench"` |
| `bucket_name` | Override the S3 bucket name. | `string` | `"<name>-<account>-<region>"` |
| `results_retention_days` | Days before S3 lifecycle expires results. `0` retains forever. | `number` | `30` |
| `tags` | Tags applied to all resources. | `map(string)` | `{}` |

## Outputs

| Name | Description |
|------|-------------|
| `bucket` | S3 bucket name. Pass to `buildbench run --bucket`. |
| `bucket_arn` | S3 bucket ARN. |
| `instance_profile` | IAM instance profile name (matches buildbench's default). |
| `role_arn` | IAM role ARN. |
