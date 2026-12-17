# Moving justinalydia.com to Amazon CloudFront, and guarding all sites

Everything here runs on JJ's laptop, where the AWS keys live, from a clone of this repo
(`git pull` on `main` first). Nothing costs extra beyond normal S3 and CloudFront use:
no WAF, no Shield Advanced, no Bot Control.

## 1. justinalydia.com (GitHub Pages stays live until step 1.4)

```sh
node tests/viewer-request.test.mjs                 # the bot rules, checked offline
AWS_PROFILE=<admin profile> scripts/provision.sh   # bucket, certificate, CloudFront, headers, deploy role
AWS_PROFILE=<admin profile> scripts/publish.sh     # upload the site
scripts/verify.sh <dxxxx.cloudfront.net>           # address printed by provision.sh; www check is skipped here
AWS_PROFILE=<admin profile> python3 scripts/switch-dns.py plan
AWS_PROFILE=<admin profile> python3 scripts/switch-dns.py apply   # saves a backup file, then switches
scripts/verify.sh                                   # the real domain, a few minutes later
```

If anything looks wrong after the switch:
`python3 scripts/switch-dns.py rollback ~/justinalydia-dns-backup-<time>.json` puts the
GitHub Pages records back.

From then on, a merged change goes live only when `scripts/publish.sh` runs (use the
`justinalydia-deploy` profile that provision.sh prints; it can only write this one bucket
and refresh this one distribution). GitHub Pages can then be turned off in the repo's
settings; keep the domain verified in GitHub's Pages settings either way.

## 2. Every other site on CloudFront

```sh
AWS_PROFILE=<admin profile> python3 fleet/guard.py                  # plan only, changes nothing
AWS_PROFILE=<admin profile> python3 fleet/guard.py apply --skip <ID> # any site to leave out
```

The plan lists every distribution in the account. Sites whose viewer-request slot already
runs their own code, and CloudFormation-made ones, are listed for a change in their own repo.

## Security notes
- Buckets: Block Public Access on, owner-enforced, encrypted, reachable only through this
  distribution's Origin Access Control; plain-HTTP requests to the bucket are denied.
- Viewers: HTTPS only, TLS 1.2 minimum, HSTS, CSP (fits the lessons: inline scripts,
  Google Fonts, Google Analytics, speech synthesis), frame-ancestors none, nosniff,
  strict referrer, Permissions-Policy.
- No account ids, keys or secrets are committed: the account id is read at run time.
