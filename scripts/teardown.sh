#!/usr/bin/env bash
# Deletes the whole environment. Usage: ./scripts/teardown.sh
# Steps: empty the S3 bucket (CloudFormation cannot delete a bucket that has files),
# delete the stack, then show the final database snapshot that is left behind on purpose.
set -euo pipefail

STACK_NAME="${STACK_NAME:-nova-dev}"

read -r -p "This deletes stack '$STACK_NAME' and everything in its S3 bucket. Type the stack name to continue: " answer
[ "$answer" = "$STACK_NAME" ] || { echo "Cancelled."; exit 1; }

BUCKET=$(aws cloudformation describe-stacks --stack-name "$STACK_NAME" \
  --query "Stacks[0].Outputs[?OutputKey=='DataBucketName'].OutputValue" --output text 2>/dev/null || true)

if [ -n "$BUCKET" ] && [ "$BUCKET" != "None" ]; then
  echo "Emptying bucket $BUCKET (current files, then old versions and delete markers)..."
  aws s3 rm "s3://$BUCKET" --recursive > /dev/null || true
  for kind in Versions DeleteMarkers; do
    OUT=$(aws s3api list-object-versions --bucket "$BUCKET" \
      --query "{Objects: ${kind}[].{Key:Key,VersionId:VersionId}}" --output json)
    if ! echo "$OUT" | grep -q '"Objects": null'; then
      aws s3api delete-objects --bucket "$BUCKET" --delete "$OUT" > /dev/null
    fi
  done
fi

echo "Deleting stack (a final database snapshot is taken first; this takes several minutes)..."
aws cloudformation delete-stack --stack-name "$STACK_NAME"
aws cloudformation wait stack-delete-complete --stack-name "$STACK_NAME"
echo "Stack deleted."

echo
echo "Final database snapshot kept for safety (costs a little storage until you delete it):"
aws rds describe-db-snapshots --snapshot-type manual \
  --query "DBSnapshots[?contains(DBSnapshotIdentifier, '${STACK_NAME}')].[DBSnapshotIdentifier,SnapshotCreateTime]" \
  --output table
echo "Delete it when you are sure: aws rds delete-db-snapshot --db-snapshot-identifier <identifier>"
