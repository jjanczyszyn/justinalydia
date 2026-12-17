#!/usr/bin/env python3
"""Point justinalydia.com and www at CloudFront, or put the old records back.

  python3 scripts/switch-dns.py plan       show what would change (default)
  python3 scripts/switch-dns.py apply      save the current records, then switch
  python3 scripts/switch-dns.py rollback ~/justinalydia-dns-backup-<time>.json

Only A, AAAA and CNAME records on justinalydia.com and www.justinalydia.com are touched.
MX, TXT and every other record stay as they are. The backup lets you go back to GitHub
Pages in one command, so the domain never points at nothing.
"""
import json, subprocess, sys, time, os
DOMAIN = 'justinalydia.com'
NAMES = [DOMAIN + '.', 'www.' + DOMAIN + '.']
TYPES = {'A', 'AAAA', 'CNAME'}
CF_ZONE = 'Z2FDTNDATAQYW2'  # the fixed hosted-zone id AWS uses for every CloudFront alias

def aws(*args):
    out = subprocess.run(['aws', *args, '--output', 'json'], check=True, capture_output=True, text=True).stdout
    return json.loads(out) if out.strip() else None

def zone_id():
    z = [h for h in aws('route53', 'list-hosted-zones-by-name', '--dns-name', DOMAIN)['HostedZones'] if h['Name'] == DOMAIN + '.']
    if not z: sys.exit('No Route 53 zone for ' + DOMAIN)
    return z[0]['Id'].split('/')[-1]

def current(zone):
    sets = aws('route53', 'list-resource-record-sets', '--hosted-zone-id', zone)['ResourceRecordSets']
    return [r for r in sets if r['Name'] in NAMES and r['Type'] in TYPES]

def cf_domain():
    for d in aws('cloudfront', 'list-distributions')['DistributionList'].get('Items', []):
        if DOMAIN in d.get('Aliases', {}).get('Items', []):
            return d['DomainName']
    sys.exit('No CloudFront distribution for ' + DOMAIN + '; run scripts/provision.sh first.')

def change(zone, changes, note):
    if not changes: print('nothing to change'); return
    for c in changes: print(c['Action'], c['ResourceRecordSet']['Name'], c['ResourceRecordSet']['Type'])
    r = aws('route53', 'change-resource-record-sets', '--hosted-zone-id', zone,
            '--change-batch', json.dumps({'Comment': note, 'Changes': changes}))
    aws('route53', 'wait', 'resource-record-sets-changed', '--id', r['ChangeInfo']['Id'])
    print('done')

def switch_changes(recs, cf):
    alias = {'HostedZoneId': CF_ZONE, 'DNSName': cf, 'EvaluateTargetHealth': False}
    ch = [{'Action': 'DELETE', 'ResourceRecordSet': r} for r in recs if r['Type'] == 'CNAME']
    for n in NAMES:
        for t in ('A', 'AAAA'):
            ch.append({'Action': 'UPSERT', 'ResourceRecordSet': {'Name': n, 'Type': t, 'AliasTarget': alias}})
    return ch

def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else 'plan'
    zone = zone_id(); recs = current(zone)
    if mode in ('plan', 'apply'):
        print('current records:'); print(json.dumps(recs, indent=1))
        ch = switch_changes(recs, cf_domain())
        if mode == 'plan':
            print('would apply:'); [print(' ', c['Action'], c['ResourceRecordSet']['Name'], c['ResourceRecordSet']['Type']) for c in ch]; return
        path = os.path.expanduser(time.strftime('~/justinalydia-dns-backup-%Y%m%d-%H%M%S.json'))
        json.dump(recs, open(path, 'w'), indent=1); print('backup saved to', path)
        change(zone, ch, 'justinalydia.com to CloudFront')
    elif mode == 'rollback':
        old = json.load(open(os.path.expanduser(sys.argv[2])))
        keep = {(r['Name'], r['Type']) for r in old}
        ch = [{'Action': 'DELETE', 'ResourceRecordSet': r} for r in recs if (r['Name'], r['Type']) not in keep]
        ch += [{'Action': 'UPSERT', 'ResourceRecordSet': r} for r in old]
        change(zone, ch, 'justinalydia.com back to previous records')
    else:
        sys.exit(__doc__)

if __name__ == '__main__':
    main()
