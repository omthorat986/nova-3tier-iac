#!/usr/bin/env bash
# Creates or updates the environment. Usage: ALERT_EMAIL=you@example.com ./scripts/deploy.sh
set -euo pipefail
cd "$(dirname "$0")/.."

STACK_NAME="${STACK_NAME:-nova-dev}"
: "${ALERT_EMAIL:?Set ALERT_EMAIL to the address that should receive alarms}"

aws cloudformation deploy \
  --template-file template.yaml \
  --stack-name "$STACK_NAME" \
  --capabilities CAPABILITY_IAM \
  --parameter-overrides EnvName="$STACK_NAME" AlertEmail="$ALERT_EMAIL"

echo
echo "Done. Outputs:"
aws cloudformation describe-stacks --stack-name "$STACK_NAME" \
  --query 'Stacks[0].Outputs[].[OutputKey,OutputValue]' --output table
echo "Remember to click the confirmation link in the email AWS sends to $ALERT_EMAIL."
