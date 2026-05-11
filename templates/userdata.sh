#!/bin/bash
# BuildBench user-data harness.
# Rendered from templates/userdata.sh by bin/buildbench. Placeholders prefixed __NAME__.

set -ex
exec > >(tee /var/log/buildbench.log) 2>&1

NAMESPACE="__NAMESPACE__"
INTERVAL=__INTERVAL__
RESULTS_BUCKET="__RESULTS_BUCKET__"
RESULTS_PREFIX="__RESULTS_PREFIX__"
BUILD_SCRIPT_S3="__BUILD_SCRIPT_S3__"
CW_CONFIG_S3="__CW_CONFIG_S3__"

TOKEN=$(curl -sf -X PUT http://169.254.169.254/latest/api/token \
  -H "X-aws-ec2-metadata-token-ttl-seconds: 600")
META() { curl -sf -H "X-aws-ec2-metadata-token: $TOKEN" "http://169.254.169.254/latest/meta-data/$1"; }

REGION=$(curl -sf http://169.254.169.254/latest/meta-data/placement/region)
INSTANCE_TYPE=$(META instance-type)
INSTANCE_ID=$(META instance-id)
RESULTS_PATH="s3://${RESULTS_BUCKET}/${RESULTS_PREFIX}/${INSTANCE_TYPE}-${INSTANCE_ID}"

mkdir -p /tmp/results

dnf install -y --allowerasing sysstat docker awscli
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

aws ec2 terminate-instances --instance-ids "$INSTANCE_ID" --region "$REGION"
