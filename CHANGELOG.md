# Changelog

## Unreleased

- Block AI crawlers: robots.txt, noai/noimageai tags on every page, and a 404 page. Add the code to host the site on Amazon CloudFront (private S3 bucket with Origin Access Control, bot-blocking CloudFront Function, security headers with CSP, least-privilege deploy role, reversible DNS switch) and a fleet script that adds the same bot block and baseline security to every CloudFront site. See docs/aws-move.md. Nothing in AWS changes until those scripts are run on the laptop.

- Add a "What I'm learning" section after Worlds (Catalan, Mandarin, drone flying), and host copies of the Catalan and Mandarin courses at /learning/catalan/ and /learning/mandarin/ (lesson 0 is each index; lessons link to each other; progress stays in the visitor's browser).

- Remove the /ciis redirect to the CIIS course WhatsApp group.

- Add /ciis redirect to the CIIS course student WhatsApp group.

- Add the On-call coaching world in second position, linking to https://oncall.justinalydia.com.

- Add handoff.md session pointer file.

- Fix Brazil sub-tab link to https://rosemary.vibesqueen.com/.

- Fix favicon: the active inline data-URI icon overrode favicon.svg; removed the duplicate and made favicon.svg a proper lotus in the brand terracotta (#c2543a).

- Add Nicaragua and Brazil sub-tabs under the Entrepreneurship world: Nicaragua links to popoyo.co, Brazil links to rosemarydream.vibesqueen.com.
- Redesign the favicon as a cleaner upright lotus flower.
