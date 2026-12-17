#!/usr/bin/env bash
# Upload the site to its S3 bucket and refresh CloudFront. Run after every merge to main
# once the site is on Amazon:  AWS_PROFILE=justinalydia-deploy scripts/publish.sh
set -euo pipefail
cd "$(dirname "$0")/.."
. infra/site.env
export AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1
[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || { echo "Check out main first." >&2; exit 1; }
git fetch -q origin main && [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || {
  echo "Local main differs from GitHub; run git pull first." >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "Uncommitted changes; publish only what's merged." >&2; exit 1; }
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
BUCKET="$BUCKET_PREFIX-$ACCOUNT"
DIST=$(aws cloudfront list-distributions \
  --query "DistributionList.Items[?Aliases.Items && contains(Aliases.Items, '$DOMAIN')].Id | [0]" --output text)
EXCLUDES=(--exclude '*' --include '*.html' --include '*.css' --include '*.js' --include '*.svg'
  --include '*.jpeg' --include '*.jpg' --include '*.png' --include '*.webp' --include '*.ico'
  --include 'robots.txt' --exclude 'infra/*' --exclude 'scripts/*' --exclude 'tests/*' --exclude '.*')
# Pages: always revalidate, so changes show at once. Images and icons: cache a day.
aws s3 sync . "s3://$BUCKET" --delete "${EXCLUDES[@]}" --exclude '*.jpeg' --exclude '*.jpg' \
  --exclude '*.png' --exclude '*.webp' --exclude '*.svg' --exclude '*.ico' \
  --cache-control 'public, max-age=0, must-revalidate'
aws s3 sync . "s3://$BUCKET" --delete "${EXCLUDES[@]}" --exclude '*.html' --exclude '*.css' \
  --exclude '*.js' --exclude 'robots.txt' --cache-control 'public, max-age=86400'
aws cloudfront create-invalidation --distribution-id "$DIST" --paths '/*' --query Invalidation.Id --output text
echo "published $(git rev-parse --short HEAD) to $BUCKET via $DIST"
