#!/bin/bash
# BuildBench user-data harness.
# Rendered from templates/userdata.sh by bin/buildbench. Placeholders prefixed __NAME__.
#
# Failure visibility:
#   The trap on EXIT uploads /var/log/cloud-init*.log and /var/log/buildbench.log
#   to S3 regardless of whether the build reached completion. If summary.json
#   is missing from the S3 prefix, look in diagnostics/ for what went wrong.
#
# IMDSv2:
#   All metadata calls go through the imds() helper, which fetches a fresh
#   token per call. Accounts that enforce IMDSv2 at the org/account level will
#   reject unauthenticated curls — there must be no bare curl to 169.254.169.254
#   anywhere in this script.

set -ex
exec > >(tee /var/log/buildbench.log) 2>&1

# Template-substituted values (known at CLI render time; no IMDS needed).
NAMESPACE="__NAMESPACE__"
INTERVAL=__INTERVAL__
RESULTS_BUCKET="__RESULTS_BUCKET__"
RESULTS_PREFIX="__RESULTS_PREFIX__"
BUILD_SCRIPT_S3="__BUILD_SCRIPT_S3__"
CW_CONFIG_S3="__CW_CONFIG_S3__"
REGION="__REGION__"
INSTANCE_TYPE="__INSTANCE_TYPE__"

# IMDSv2 helper. Fetches a fresh token per call so we never depend on a
# long-lived token; required when the account enforces IMDSv2.
imds() {
  local token
  token=$(curl -sf -X PUT http://169.254.169.254/latest/api/token \
    -H "X-aws-ec2-metadata-token-ttl-seconds: 60") || return 1
  curl -sf -H "X-aws-ec2-metadata-token: $token" \
    "http://169.254.169.254/latest/meta-data/$1"
}

# Install the AWS CLI before anything else can fail. The EXIT trap depends on
# `aws` being on PATH. AL2023 ships awscli-v2 in dnf.
dnf install -y --allowerasing awscli || true

# EXIT trap: always upload diagnostics, always self-terminate. Best-effort.
# Set NOW, before any other call that can fail.
INSTANCE_ID=""
cleanup() {
  EXIT_CODE=$?
  set +e
  [[ -z "$INSTANCE_ID" ]] && INSTANCE_ID=$(imds instance-id 2>/dev/null || echo "bootstrap-failed")
  local diag="s3://${RESULTS_BUCKET}/${RESULTS_PREFIX}/${INSTANCE_TYPE}-${INSTANCE_ID}/diagnostics"

  {
    echo "exit_code=$EXIT_CODE"
    echo "instance_id=$INSTANCE_ID"
    echo "instance_type=$INSTANCE_TYPE"
    echo "region=$REGION"
    echo "epoch=$(date +%s)"
    echo "uptime=$(uptime)"
    cloud-init status --long 2>&1 || true
  } > /var/log/buildbench-exit.txt

  if command -v aws >/dev/null 2>&1; then
    aws s3 cp /var/log/buildbench.log        "$diag/buildbench.log"        --region "$REGION" 2>/dev/null || true
    aws s3 cp /var/log/buildbench-exit.txt   "$diag/exit.txt"              --region "$REGION" 2>/dev/null || true
    aws s3 cp /var/log/cloud-init.log        "$diag/cloud-init.log"        --region "$REGION" 2>/dev/null || true
    aws s3 cp /var/log/cloud-init-output.log "$diag/cloud-init-output.log" --region "$REGION" 2>/dev/null || true
    if [[ "$INSTANCE_ID" != "bootstrap-failed" ]]; then
      aws ec2 terminate-instances --instance-ids "$INSTANCE_ID" --region "$REGION" 2>/dev/null || true
    fi
  fi
}
trap cleanup EXIT

# Safe to call IMDS now — trap is armed.
INSTANCE_ID=$(imds instance-id)
RESULTS_PATH="s3://${RESULTS_BUCKET}/${RESULTS_PREFIX}/${INSTANCE_TYPE}-${INSTANCE_ID}"

mkdir -p /tmp/results

dnf install -y --allowerasing sysstat docker
rpm -Uvh https://amazoncloudwatch-agent.s3.amazonaws.com/amazon_linux/arm64/latest/amazon-cloudwatch-agent.rpm || true
systemctl enable --now docker

aws s3 cp "$CW_CONFIG_S3" /opt/aws/amazon-cloudwatch-agent/etc/buildbench.json --region "$REGION"
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -a fetch-config -m ec2 -s -c file:/opt/aws/amazon-cloudwatch-agent/etc/buildbench.json

mkdir -p /var/log/sa
/usr/lib64/sa/sa1 "$INTERVAL" 32767 &
SAR_PID=$!

aws s3 cp "$BUILD_SCRIPT_S3" /tmp/build.sh --region "$REGION"
chmod +x /tmp/build.sh

BUILD_START=$(date +%s)
set +e
/tmp/build.sh > /tmp/results/build.log 2>&1
BUILD_EXIT=$?
set -e
BUILD_END=$(date +%s)
DURATION=$((BUILD_END - BUILD_START))

kill "$SAR_PID" 2>/dev/null || true
sleep 5
sar -r       > /tmp/results/memory.txt    || true
sar -u ALL   > /tmp/results/cpu.txt       || true
sar -d -p    > /tmp/results/disk.txt      || true
sar -n DEV   > /tmp/results/network.txt   || true
sar -q       > /tmp/results/load.txt      || true
sar -w       > /tmp/results/context-switches.txt || true
sar -S       > /tmp/results/swap.txt      || true
cp /var/log/sa/sa* /tmp/results/ 2>/dev/null || true

PEAK_USED_KB=$(sar -r | awk '/^[0-9]/ {print $4}' | sort -n | tail -1)
PEAK_USED_KB=${PEAK_USED_KB:-0}
PEAK_USED_MB=$((PEAK_USED_KB / 1024))

cat > /tmp/results/summary.json <<EOF
{
  "instance_type": "$INSTANCE_TYPE",
  "instance_id": "$INSTANCE_ID",
  "region": "$REGION",
  "namespace": "$NAMESPACE",
  "collection_interval_seconds": $INTERVAL,
  "build_duration_seconds": $DURATION,
  "build_exit_code": $BUILD_EXIT,
  "peak_memory_used_mb": $PEAK_USED_MB,
  "build_start_epoch": $BUILD_START,
  "build_end_epoch": $BUILD_END
}
EOF

aws s3 cp /tmp/results/ "$RESULTS_PATH/" --recursive --region "$REGION"

# Normal-path exit. The trap also fires, uploads diagnostic logs, and terminates.
