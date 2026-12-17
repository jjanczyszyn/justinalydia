// CloudFront Function (cloudfront-js-2.0), viewer-request, shared by JJ's sites on Amazon.
// Turns away AI and scraper crawlers that name themselves (403) and lets everyone else,
// search engines included, through unchanged. /robots.txt stays readable for everyone.
// The list must match infra/viewer-request.js (tests/viewer-request.test.mjs checks this).
var BLOCKED = /(gptbot|chatgpt-user|oai-searchbot|claudebot|claude-web|claude-user|claude-searchbot|anthropic-ai|ccbot|perplexitybot|perplexity-user|bytespider|amazonbot|meta-externalagent|meta-externalfetcher|facebookbot|applebot-extended|cohere-ai|cohere-training-data-crawler|diffbot|google-cloudvertexbot|imagesiftbot|omgili|youbot|ai2bot|timpibot|petalbot|scrapy|img2dataset|webzio-extended|duckassistbot|mistralai-user|deepseekbot|panscient|friendlycrawler|velenpublicwebcrawler|iaskspider|kangaroo bot|sidetrade|semrushbot-ocob|bedrockbot|novaact|crawl4ai|firecrawl)/i;

function handler(event) {
  var req = event.request;
  var ua = req.headers['user-agent'] ? req.headers['user-agent'].value : '';
  if (req.uri !== '/robots.txt' && BLOCKED.test(ua)) {
    return { statusCode: 403, statusDescription: 'Forbidden' };
  }
  return req;
}
