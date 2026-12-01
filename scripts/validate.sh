#!/usr/bin/env bash
# Validates the template in three steps. Nothing is created in your AWS account except an empty,
# unexecuted change set (AWS's "plan"). Usage: ALERT_EMAIL=you@example.com ./scripts/validate.sh
set -euo pipefail
cd "$(dirname "$0")/.."
export AWS_PAGER=""

STACK_NAME="${STACK_NAME:-nova-dev}"
ALERT_EMAIL="${ALERT_EMAIL:-you@example.com}"

echo "1/3  Lint the template (offline, no AWS needed)"
cfn-lint template.yaml
echo "     OK"

echo "2/3  AWS syntax check"
aws cloudformation validate-template --template-body file://template.yaml > /dev/null
echo "     OK"

echo "3/3  Dry run: create a change set but do NOT execute it"
aws cloudformation deploy \
  --template-file template.yaml \
  --stack-name "$STACK_NAME" \
  --capabilities CAPABILITY_IAM \
  --parameter-overrides EnvName="$STACK_NAME" AlertEmail="$ALERT_EMAIL" \
  --no-execute-changeset

CHANGE_SET=$(aws cloudformation list-change-sets --stack-name "$STACK_NAME" \
  --query 'Summaries[0].ChangeSetName' --output text)
echo
echo "Resources this template WOULD create:"
aws cloudformation describe-change-set --stack-name "$STACK_NAME" --change-set-name "$CHANGE_SET" \
  --query 'Changes[].ResourceChange.[Action,LogicalResourceId,ResourceType]' --output table

echo
echo "Dry run finished. Nothing was created. To discard the pending change set and stack shell:"
echo "  aws cloudformation delete-stack --stack-name $STACK_NAME"
