# buildbench

Measure builds on the target hardware, not on your laptop.

`buildbench` launches a self-terminating spot instance, runs your build, collects metrics from two independent sources (CloudWatch Agent for live observability, sysstat for forensic depth), uploads the results to S3, and shuts down. Total cost per run is fractions of a penny. Total wall-clock time is "however long your build takes" plus about 90 seconds of bootstrap.

The problem this solves: Docker Desktop on macOS reports memory numbers that include the Linux VM's overhead — the build itself uses a fraction of what the hypervisor reports. If you size Kubernetes resource requests, Karpenter node pools, or self-hosted runners based on those numbers, you reserve memory that nothing ever uses.

Stop guessing. Measure on the target. It costs less than a penny.

## Quickstart

```bash
# Provision the AWS side once
cd terraform && terraform init && terraform apply -auto-approve
export BUCKET=$(terraform output -raw bucket)
cd ..

# Run a benchmark
./bin/buildbench run \
  --instance-type r6g.large \
  --script ./examples/hello-build/build.sh \
  --bucket "$BUCKET"
```

The CLI prints the instance ID, a live CloudWatch URL, and an S3 path. The instance terminates itself when the build finishes. `summary.json` in S3 has the duration, peak memory, and exit code.

## Architecture

The harness runs two collection systems in parallel because they answer different questions.

**CloudWatch Agent** streams metrics to a custom namespace at 2-second resolution: memory, CPU, disk I/O, network, swap. The dashboard updates while the build runs. If something goes sideways — an OOM kill, a disk filling up, a network timeout — you see it before the instance terminates.

**sysstat** writes the same data into a binary `sa` file on local disk. After the build finishes, `sar -r` extracts memory, `sar -u` extracts CPU, `sar -d` extracts disk throughput. The file ships to S3 alongside `summary.json`, giving you full post-mortem depth without per-metric query costs.

This is the Brendan Gregg methodology applied to ephemeral instances: the kernel instruments everything, you turn on the collection daemon, and you query the binary later. No sampling loops, no `while true; do cat /proc/meminfo`, no per-metric API calls during the hot path.

## What the CLI does

1. Resolves the target hardware. If you pass an ARM instance type (`r6g.*`, `c7g.*`, `m7g.*`), it finds the latest Amazon Linux 2023 arm64 AMI. For x86, it finds the x86_64 AMI.
2. Resolves the network. Defaults to the first default-VPC subnet in the region and that VPC's default security group. Override with `--subnet-id` and `--security-group`.
3. Uploads your build script and the CloudWatch Agent config to S3.
4. Renders the user-data template with your parameters.
5. Calls `aws ec2 run-instances` with `MarketType=spot` and a tag of `managed-by=buildbench`.
6. Prints the live CloudWatch URL and the S3 results path.

The user-data script installs sysstat, Docker, and the CloudWatch Agent; starts sysstat in the background; downloads your build script from S3; runs it; tears the collection down; assembles `summary.json`; uploads everything to S3; and calls `terminate-instances` on itself.

## CLI reference

`buildbench --help` prints the full reference. The required flags are `--instance-type`, `--script`, and `--bucket`. Everything else has a default that works for a default-VPC AWS account.

## Terraform module

`terraform/` contains the module that creates the S3 bucket, the IAM role, and the instance profile. The self-terminate permission is scoped by tag: only instances with `managed-by=buildbench` can be terminated by the role. A misconfigured build script cannot reach other workload.

```hcl
module "buildbench" {
  source                 = "github.com/fizz/buildbench//terraform"
  results_retention_days = 30
}
```

See `terraform/README.md` for inputs and outputs.

## The pattern

This is not specific to Docker builds. The harness answers one question: "How fast does X run on Y, and how much memory does it need?" Swap the Dockerfile for a machine learning training script, a compiler benchmark, a database import, a video transcode. Swap the instance type for any hardware question — Graviton vs. Intel, GPU vs. CPU, io2 vs. gp3, current generation vs. previous.

The instrumentation is the same regardless of workload. The cost is always fractions of a penny because spot instances bill by the second and the instance doesn't survive past the measurement.

## Gotchas

A few things bite people the first time.

**Spot capacity.** Larger instance types in popular AZs run out. If `run-instances` errors with `InsufficientInstanceCapacity`, try a different AZ or step down a size. For benchmarking, you only need one instance for a few minutes — pass `--no-spot` if you want guaranteed capacity.

**Default security group egress.** A fresh VPC's default security group allows all outbound traffic. If someone has tightened it, the instance can't reach Docker Hub, the CloudWatch Agent endpoint, or your S3 bucket. The build will hang on `dnf install` with no error. Pass `--security-group` with a known-good SG.

**Private repos.** If your build script clones from a private repo, the spot instance has no credentials. Embed the source in the build script, use AWS CodeCommit with the instance role, or pre-stage the source in S3.

## Background

`buildbench` started with a 16 GB Docker image that Docker Desktop reported as needing 5 GiB of memory. The actual build on Graviton needed under 1.5 GiB. The longform writeup is at [ferkakta.dev — I was guessing build times from my laptop. A six-cent spot instance proved me wrong.](https://ferkakta.dev/blog/spot-instance-benchmarking/)

The sysstat lineage comes from a decade of Linux administration before "observability" was a vendor category. The kernel already instruments everything you need. `sar -r`, `sar -u`, `sar -d` — the data is there, in a compact binary format designed for exactly this. The CloudWatch Agent is the AWS-native version of the same principle.

## License

MIT — see [LICENSE](LICENSE).
