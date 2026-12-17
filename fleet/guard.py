#!/usr/bin/env python3
"""Add AI-bot blocking and baseline security to every CloudFront site in the AWS account.

  python3 fleet/guard.py                      plan: show every site and what would change
  python3 fleet/guard.py apply                make the changes
  python3 fleet/guard.py apply --skip E123 --skip E456   leave those distributions alone

What apply does, per distribution (nothing else is touched):
  * attaches the shared function jj-ai-bot-block (fleet/ai-bot-block.js) to every
    behaviour whose viewer-request slot is free. A behaviour that already runs its own
    function or Lambda@Edge there is reported, because the block must go into that code.
  * attaches the jj-baseline-security headers policy (fleet/baseline-headers.json)
    where a behaviour has no headers policy; an existing policy is kept and reported.
  * sets viewers to HTTPS only (redirect) and TLS 1.2 minimum where they were looser.
  * turns on all four S3 Block Public Access switches on buckets served through Origin
    Access Control or an origin access identity (website-endpoint buckets are reported).
Distributions made by CloudFormation, and justinalydia.com (its own setup), are skipped
and reported, so a stack update never fights this script. Free: no WAF, no paid add-ons.
"""
import json, subprocess, sys, pathlib, tempfile
HERE = pathlib.Path(__file__).parent
FN, HP = 'jj-ai-bot-block', 'jj-baseline-security'
SELF_ALIAS = 'justinalydia.com'

def aws(*a, ok_fail=False):
    p = subprocess.run(['aws', *a, '--output', 'json'], capture_output=True, text=True)
    if p.returncode:
        if ok_fail: return None
        sys.exit(f"aws {' '.join(a[:2])} failed: {p.stderr.strip()}")
    return json.loads(p.stdout) if p.stdout.strip() else {}

def tmpjson(obj):
    f = tempfile.NamedTemporaryFile('w', suffix='.json', delete=False); json.dump(obj, f); f.close()
    return 'file://' + f.name

def ensure_function():
    code = 'fileb://' + str(HERE / 'ai-bot-block.js'); cfg = 'Comment=AI bot block (shared),Runtime=cloudfront-js-2.0'
    d = aws('cloudfront', 'describe-function', '--name', FN, ok_fail=True)
    if d: etag = aws('cloudfront', 'update-function', '--name', FN, '--if-match', d['ETag'], '--function-code', code, '--function-config', cfg)['ETag']
    else: etag = aws('cloudfront', 'create-function', '--name', FN, '--function-code', code, '--function-config', cfg)['ETag']
    aws('cloudfront', 'publish-function', '--name', FN, '--if-match', etag)
    return aws('cloudfront', 'describe-function', '--name', FN, '--stage', 'LIVE')['FunctionSummary']['FunctionMetadata']['FunctionARN']

def ensure_headers():
    cfg = json.loads((HERE / 'baseline-headers.json').read_text()); cfg['Name'] = HP
    items = aws('cloudfront', 'list-response-headers-policies', '--type', 'custom')['ResponseHeadersPolicyList'].get('Items', [])
    for i in items:
        if i['ResponseHeadersPolicy']['ResponseHeadersPolicyConfig']['Name'] == HP:
            pid = i['ResponseHeadersPolicy']['Id']; etag = aws('cloudfront', 'get-response-headers-policy', '--id', pid)['ETag']
            aws('cloudfront', 'update-response-headers-policy', '--id', pid, '--if-match', etag, '--response-headers-policy-config', tmpjson(cfg))
            return pid
    return aws('cloudfront', 'create-response-headers-policy', '--response-headers-policy-config', tmpjson(cfg))['ResponseHeadersPolicy']['Id']

def behaviours(cfg):
    yield 'default', cfg['DefaultCacheBehavior']
    for b in cfg.get('CacheBehaviors', {}).get('Items', []) or []:
        yield b['PathPattern'], b

def viewer_request_busy(b):
    for f in (b.get('FunctionAssociations', {}).get('Items') or []):
        if f['EventType'] == 'viewer-request': return 'function ' + f['FunctionARN'].split('/')[-1]
    for l in (b.get('LambdaFunctionAssociations', {}).get('Items') or []):
        if l['EventType'] == 'viewer-request': return 'Lambda@Edge ' + l['LambdaFunctionARN'].split(':')[-2]
    return None

def main():
    args = sys.argv[1:]; apply = bool(args) and args[0] == 'apply'
    skip = {args[i + 1] for i, a in enumerate(args) if a == '--skip' and i + 1 < len(args)}
    dists = aws('cloudfront', 'list-distributions')['DistributionList'].get('Items', [])
    fn_arn = hp_id = None
    if apply: fn_arn, hp_id = ensure_function(), ensure_headers()
    todo_code, notes = [], []
    for d in dists:
        did = d['Id']; aliases = d.get('Aliases', {}).get('Items', []) or [d['DomainName']]
        name = ', '.join(aliases)
        tags = {t['Key']: t['Value'] for t in aws('cloudfront', 'list-tags-for-resource', '--resource', d['ARN'])['Tags'].get('Items', [])}
        if did in skip: print(f'SKIP {did} {name} (you asked)'); continue
        if SELF_ALIAS in aliases: print(f'SKIP {did} {name} (set up by scripts/provision.sh)'); continue
        if 'aws:cloudformation:stack-name' in tags:
            print(f"SKIP {did} {name} (CloudFormation stack {tags['aws:cloudformation:stack-name']}: change it in that stack's template)")
            todo_code.append(f"{name}: add the bot block and headers in stack {tags['aws:cloudformation:stack-name']}"); continue
        full = aws('cloudfront', 'get-distribution-config', '--id', did); cfg, etag = full['DistributionConfig'], full['ETag']
        changes = []
        for path, b in behaviours(cfg):
            busy = viewer_request_busy(b)
            if busy: todo_code.append(f'{name} [{path}]: viewer-request already runs {busy}; add the bot check to that code')
            else:
                changes.append(f'[{path}] attach {FN}')
                if apply:
                    fa = b.setdefault('FunctionAssociations', {'Quantity': 0, 'Items': []}); fa.setdefault('Items', [])
                    fa['Items'].append({'FunctionARN': fn_arn, 'EventType': 'viewer-request'}); fa['Quantity'] = len(fa['Items'])
            if b.get('ResponseHeadersPolicyId'):
                notes.append(f'{name} [{path}]: keeps its own headers policy {b["ResponseHeadersPolicyId"]} (check it has HSTS, nosniff, CSP)')
            else:
                changes.append(f'[{path}] add {HP} headers')
                if apply: b['ResponseHeadersPolicyId'] = hp_id
            if b['ViewerProtocolPolicy'] == 'allow-all':
                changes.append(f'[{path}] HTTPS only'); b['ViewerProtocolPolicy'] = 'redirect-to-https'
        vc = cfg['ViewerCertificate']
        if not vc.get('CloudFrontDefaultCertificate') and vc.get('MinimumProtocolVersion', '') < 'TLSv1.2_2021':
            changes.append(f"TLS minimum {vc.get('MinimumProtocolVersion')} -> TLSv1.2_2021"); vc['MinimumProtocolVersion'] = 'TLSv1.2_2021'
        for o in cfg['Origins']['Items']:
            dn = o['DomainName']
            if '.s3-website' in dn:
                notes.append(f'{name}: origin {dn} is a public S3 website endpoint; move it to Origin Access Control')
            elif '.s3.' in dn and (o.get('OriginAccessControlId') or o.get('S3OriginConfig', {}).get('OriginAccessIdentity')):
                bucket = dn.split('.s3.')[0]
                pab = aws('s3api', 'get-public-access-block', '--bucket', bucket, ok_fail=True)
                c = (pab or {}).get('PublicAccessBlockConfiguration', {})
                if not all(c.get(k) for k in ('BlockPublicAcls', 'IgnorePublicAcls', 'BlockPublicPolicy', 'RestrictPublicBuckets')):
                    changes.append(f'bucket {bucket}: Block Public Access on')
                    if apply: aws('s3api', 'put-public-access-block', '--bucket', bucket, '--public-access-block-configuration',
                                  'BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true')
                if o.get('S3OriginConfig', {}).get('OriginAccessIdentity'):
                    notes.append(f'{name}: bucket {bucket} uses the older origin access identity; Origin Access Control is the current kind')
        print(f"{'APPLY' if apply else 'PLAN '} {did} {name}: " + ('; '.join(changes) if changes else 'nothing to change'))
        if apply and changes:
            aws('cloudfront', 'update-distribution', '--id', did, '--if-match', etag, '--distribution-config', tmpjson(cfg))
    if todo_code:
        print('\nNeeds a change in that site\'s own code (the script left these alone):'); [print(' -', t) for t in todo_code]
    if notes:
        print('\nNotes:'); [print(' -', n) for n in notes]
    if not apply: print('\nNothing changed. Run "python3 fleet/guard.py apply" to make these changes.')

if __name__ == '__main__':
    main()
