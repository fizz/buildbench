# hello-build

The smallest reproducible benchmark. Builds the official Redis Docker image from upstream source — no private credentials, no proprietary code, no setup.

Use this to verify your buildbench install before pointing it at your real build.

## Run it

```bash
# Provision the AWS side once (S3 bucket + IAM)
cd ../../terraform
terraform init && terraform apply -auto-approve
BUCKET=$(terraform output -raw bucket)
cd -

# Run the benchmark
buildbench run \
  --instance-type r6g.large \
  --script ./build.sh \
  --bucket "$BUCKET" \
  --namespace HelloBuild
```

## Expected output

The CLI prints the instance ID, the live CloudWatch URL, and the S3 path. The instance terminates itself when the build finishes.

A successful run drops `summary.json` in S3 with the duration, peak memory, and exit code. The Redis build on a fresh r6g.large takes a few minutes and peaks under 1 GiB of memory.

## What this proves

If `summary.json` shows `build_exit_code: 0`, the full pipeline works: AMI selection, instance launch, sysstat collection, CloudWatch Agent registration, build execution, S3 upload, self-termination. From there, swap `build.sh` for whatever you actually want to measure.
