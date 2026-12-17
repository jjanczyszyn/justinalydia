#!/usr/bin/env bash
# One-time setup of justinalydia.com on Amazon: private S3 bucket (Block Public Access,
# reachable only through CloudFront Origin Access Control), HTTPS certificate, CloudFront
# with the bot-blocking function and security headers. Safe to re-run: it updates what exists.
# It does NOT touch the live site's DNS; scripts/switch-dns.sh does that, after verify.sh passes.
# Run from the repo root with an admin AWS profile:  AWS_PROFILE=<admin> scripts/provision.sh
set -euo pipefail
cd "$(dirname "$0")/.."
. infra/site.env
export AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
BUCKET="$BUCKET_PREFIX-$ACCOUNT"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
say() { printf '\n== %s\n' "$*"; }

say "Route 53 zone"
ZONE=$(aws route53 list-hosted-zones-by-name --dns-name "$DOMAIN" \
  --query "HostedZones[?Name=='$DOMAIN.'].Id | [0]" --output text)
[ "$ZONE" != "None" ] && [ -n "$ZONE" ] || { echo "No Route 53 hosted zone for $DOMAIN. Stop." >&2; exit 1; }
ZONE=${ZONE##*/}; echo "zone $ZONE"

say "S3 bucket $BUCKET (private)"
if ! aws s3api head-bucket --bucket "$BUCKET" 2>/dev/null; then
  aws s3api create-bucket --bucket "$BUCKET" >/dev/null
fi
aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-ownership-controls --bucket "$BUCKET" \
  --ownership-controls 'Rules=[{ObjectOwnership=BucketOwnerEnforced}]'
aws s3api put-bucket-encryption --bucket "$BUCKET" --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"},"BucketKeyEnabled":true}]}'
aws s3api put-bucket-versioning --bucket "$BUCKET" --versioning-configuration Status=Enabled
aws s3api put-bucket-lifecycle-configuration --bucket "$BUCKET" --lifecycle-configuration \
  '{"Rules":[{"ID":"old-versions-30d","Status":"Enabled","Filter":{},"NoncurrentVersionExpiration":{"NoncurrentDays":30}}]}'

say "HTTPS certificate for $DOMAIN and $WWW"
CERT=$(aws acm list-certificates --certificate-statuses ISSUED --includes keyTypes=RSA_2048,EC_prime256v1 \
  --query "CertificateSummaryList[?DomainName=='$DOMAIN'].CertificateArn | [0]" --output text)
if [ "$CERT" != "None" ] && [ -n "$CERT" ]; then
  SANS=$(aws acm describe-certificate --certificate-arn "$CERT" --query Certificate.SubjectAlternativeNames --output text)
  case " $SANS " in *" $WWW "*|*" *.$DOMAIN "*) ;; *) CERT=None;; esac
fi
if [ "$CERT" = "None" ] || [ -z "$CERT" ]; then
  CERT=$(aws acm list-certificates --certificate-statuses PENDING_VALIDATION \
    --query "CertificateSummaryList[?DomainName=='$DOMAIN'].CertificateArn | [0]" --output text)
  if [ "$CERT" = "None" ] || [ -z "$CERT" ]; then
    CERT=$(aws acm request-certificate --domain-name "$DOMAIN" --subject-alternative-names "$WWW" \
      --validation-method DNS --key-algorithm EC_prime256v1 --query CertificateArn --output text)
    sleep 10
  fi
  # Validation records are extra CNAMEs (_xxxx.justinalydia.com); they don't touch the live site.
  aws acm describe-certificate --certificate-arn "$CERT" \
    --query 'Certificate.DomainValidationOptions[].ResourceRecord' --output json > "$TMP/v.json"
  python3 - "$TMP/v.json" > "$TMP/vbatch.json" <<'PY'
import json,sys
recs={(r['Name'],r['Value']) for r in json.load(open(sys.argv[1])) if r}
print(json.dumps({"Changes":[{"Action":"UPSERT","ResourceRecordSet":{"Name":n,"Type":"CNAME","TTL":300,"ResourceRecords":[{"Value":v}]}} for n,v in sorted(recs)]}))
PY
  aws route53 change-resource-record-sets --hosted-zone-id "$ZONE" --change-batch "file://$TMP/vbatch.json" >/dev/null
  echo "waiting for the certificate (usually a few minutes)..."
  aws acm wait certificate-validated --certificate-arn "$CERT"
fi
echo "cert ok"

say "Bot-blocking function $FUNCTION_NAME"
node tests/viewer-request.test.mjs
if ETAG=$(aws cloudfront describe-function --name "$FUNCTION_NAME" --query ETag --output text 2>/dev/null); then
  ETAG=$(aws cloudfront update-function --name "$FUNCTION_NAME" --if-match "$ETAG" \
    --function-code fileb://infra/viewer-request.js \
    --function-config Comment="AI bot block, www redirect, folder index",Runtime=cloudfront-js-2.0 --query ETag --output text)
else
  ETAG=$(aws cloudfront create-function --name "$FUNCTION_NAME" \
    --function-code fileb://infra/viewer-request.js \
    --function-config Comment="AI bot block, www redirect, folder index",Runtime=cloudfront-js-2.0 --query ETag --output text)
fi
aws cloudfront publish-function --name "$FUNCTION_NAME" --if-match "$ETAG" >/dev/null
FN_ARN=$(aws cloudfront describe-function --name "$FUNCTION_NAME" --stage LIVE \
  --query FunctionSummary.FunctionMetadata.FunctionARN --output text)

say "Security headers policy $HEADERS_POLICY_NAME"
python3 -c "import json,sys; d=json.load(open('infra/headers-policy.json')); d['Name']=sys.argv[1]; print(json.dumps(d))" \
  "$HEADERS_POLICY_NAME" > "$TMP/hp.json"
HP=$(aws cloudfront list-response-headers-policies --type custom \
  --query "ResponseHeadersPolicyList.Items[?ResponseHeadersPolicy.ResponseHeadersPolicyConfig.Name=='$HEADERS_POLICY_NAME'].ResponseHeadersPolicy.Id | [0]" --output text)
if [ "$HP" = "None" ] || [ -z "$HP" ]; then
  HP=$(aws cloudfront create-response-headers-policy --response-headers-policy-config "file://$TMP/hp.json" \
    --query ResponseHeadersPolicy.Id --output text)
else
  HPE=$(aws cloudfront get-response-headers-policy --id "$HP" --query ETag --output text)
  aws cloudfront update-response-headers-policy --id "$HP" --if-match "$HPE" \
    --response-headers-policy-config "file://$TMP/hp.json" >/dev/null
fi

say "Origin access control"
OAC=$(aws cloudfront list-origin-access-controls \
  --query "OriginAccessControlList.Items[?Name=='$BUCKET'].Id | [0]" --output text)
if [ "$OAC" = "None" ] || [ -z "$OAC" ]; then
  OAC=$(aws cloudfront create-origin-access-control --origin-access-control-config \
    "Name=$BUCKET,SigningProtocol=sigv4,SigningBehavior=always,OriginAccessControlOriginType=s3" \
    --query OriginAccessControl.Id --output text)
fi

say "CloudFront distribution"
python3 - "$DOMAIN" "$WWW" "$BUCKET" "$OAC" "$CERT" "$FN_ARN" "$HP" "$CACHE_POLICY_ID" > "$TMP/dist.json" <<'PY'
import json,sys,time
domain,www,bucket,oac,cert,fn,hp,cache=sys.argv[1:]
print(json.dumps({
 "CallerReference": f"{domain}-{int(time.time())}",
 "Aliases": {"Quantity":2,"Items":[domain,www]},
 "DefaultRootObject": "index.html", "Comment": f"{domain} (jjanczyszyn/justinalydia)",
 "Enabled": True, "HttpVersion": "http2and3", "IsIPV6Enabled": True, "PriceClass": "PriceClass_100",
 "Origins": {"Quantity":1,"Items":[{"Id":"s3","DomainName":f"{bucket}.s3.us-east-1.amazonaws.com",
   "OriginAccessControlId":oac,"S3OriginConfig":{"OriginAccessIdentity":""}}]},
 "DefaultCacheBehavior": {"TargetOriginId":"s3","ViewerProtocolPolicy":"redirect-to-https","Compress":True,
   "CachePolicyId":cache,"ResponseHeadersPolicyId":hp,
   "AllowedMethods":{"Quantity":2,"Items":["GET","HEAD"],"CachedMethods":{"Quantity":2,"Items":["GET","HEAD"]}},
   "FunctionAssociations":{"Quantity":1,"Items":[{"FunctionARN":fn,"EventType":"viewer-request"}]}},
 "CustomErrorResponses": {"Quantity":2,"Items":[
   {"ErrorCode":403,"ResponsePagePath":"/404.html","ResponseCode":"404","ErrorCachingMinTTL":60},
   {"ErrorCode":404,"ResponsePagePath":"/404.html","ResponseCode":"404","ErrorCachingMinTTL":60}]},
 "ViewerCertificate": {"ACMCertificateArn":cert,"SSLSupportMethod":"sni-only","MinimumProtocolVersion":"TLSv1.2_2021"}}))
PY
DIST=$(aws cloudfront list-distributions \
  --query "DistributionList.Items[?Aliases.Items && contains(Aliases.Items, '$DOMAIN')].Id | [0]" --output text)
if [ "$DIST" = "None" ] || [ -z "$DIST" ]; then
  DIST=$(aws cloudfront create-distribution --distribution-config "file://$TMP/dist.json" --query Distribution.Id --output text)
else
  DE=$(aws cloudfront get-distribution-config --id "$DIST" --query ETag --output text)
  python3 -c "import json,sys; c=json.load(open(sys.argv[1])); c['CallerReference']=sys.argv[2]; print(json.dumps(c))" \
    "$TMP/dist.json" "$(aws cloudfront get-distribution-config --id "$DIST" --query DistributionConfig.CallerReference --output text)" > "$TMP/dist2.json"
  aws cloudfront update-distribution --id "$DIST" --if-match "$DE" --distribution-config "file://$TMP/dist2.json" >/dev/null
fi
echo "distribution $DIST"

say "Bucket policy: only this distribution may read"
aws s3api put-bucket-policy --bucket "$BUCKET" --policy "{\"Version\":\"2012-10-17\",\"Statement\":[
 {\"Sid\":\"CloudFrontRead\",\"Effect\":\"Allow\",\"Principal\":{\"Service\":\"cloudfront.amazonaws.com\"},
  \"Action\":\"s3:GetObject\",\"Resource\":\"arn:aws:s3:::$BUCKET/*\",
  \"Condition\":{\"StringEquals\":{\"AWS:SourceArn\":\"arn:aws:cloudfront::$ACCOUNT:distribution/$DIST\"}}},
 {\"Sid\":\"HttpsOnly\",\"Effect\":\"Deny\",\"Principal\":\"*\",\"Action\":\"s3:*\",
  \"Resource\":[\"arn:aws:s3:::$BUCKET\",\"arn:aws:s3:::$BUCKET/*\"],
  \"Condition\":{\"Bool\":{\"aws:SecureTransport\":\"false\"}}}]}"

say "Least-privilege deploy role $DEPLOY_ROLE_NAME"
ME=$(aws sts get-caller-identity --query Arn --output text)
case "$ME" in *:assumed-role/*) R=${ME#*:assumed-role/}; ME="arn:aws:iam::$ACCOUNT:role/${R%%/*}";; esac
cat > "$TMP/trust.json" <<JSON
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"AWS":"$ME"},"Action":"sts:AssumeRole"}]}
JSON
if ! aws iam get-role --role-name "$DEPLOY_ROLE_NAME" >/dev/null 2>&1; then
  aws iam create-role --role-name "$DEPLOY_ROLE_NAME" --assume-role-policy-document "file://$TMP/trust.json" \
    --max-session-duration 3600 >/dev/null
else
  aws iam update-assume-role-policy --role-name "$DEPLOY_ROLE_NAME" --policy-document "file://$TMP/trust.json"
fi
sed -e "s/__BUCKET__/$BUCKET/g" -e "s/__ACCOUNT__/$ACCOUNT/g" -e "s/__DIST__/$DIST/g" infra/deploy-policy.json > "$TMP/dp.json"
aws iam put-role-policy --role-name "$DEPLOY_ROLE_NAME" --policy-name publish-site --policy-document "file://$TMP/dp.json"

CF=$(aws cloudfront get-distribution --id "$DIST" --query Distribution.DomainName --output text)
say "Done"
echo "CloudFront address: https://$CF  (live DNS unchanged)"
echo "Next: scripts/publish.sh, then scripts/verify.sh, then scripts/switch-dns.sh"
echo "Optional ~/.aws/config profile for least-privilege publishing:"
echo "  [profile justinalydia-deploy]"
echo "  role_arn = arn:aws:iam::$ACCOUNT:role/$DEPLOY_ROLE_NAME"
echo "  source_profile = ${AWS_PROFILE:-default}"
