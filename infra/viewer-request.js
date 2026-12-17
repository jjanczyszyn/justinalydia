// CloudFront Function (cloudfront-js-2.0), viewer-request, for justinalydia.com.
// 1. Turns away AI and scraper crawlers that name themselves (403). They can
//    still read /robots.txt, which tells them the same thing politely.
//    Search engines (Googlebot, Bingbot, DuckDuckBot, Applebot) are not listed,
//    so the site stays in search results.
// 2. Sends www.justinalydia.com to justinalydia.com.
// 3. Serves folder pages the way GitHub Pages did: /x/ -> /x/index.html,
//    and /x (no file extension) -> 301 /x/.
var BLOCKED = /(gptbot|chatgpt-user|oai-searchbot|claudebot|claude-web|claude-user|claude-searchbot|anthropic-ai|ccbot|perplexitybot|perplexity-user|bytespider|amazonbot|meta-externalagent|meta-externalfetcher|facebookbot|applebot-extended|cohere-ai|cohere-training-data-crawler|diffbot|google-cloudvertexbot|imagesiftbot|omgili|youbot|ai2bot|timpibot|petalbot|scrapy|img2dataset|webzio-extended|duckassistbot|mistralai-user|deepseekbot|panscient|friendlycrawler|velenpublicwebcrawler|iaskspider|kangaroo bot|sidetrade|semrushbot-ocob|bedrockbot|novaact|crawl4ai|firecrawl)/i;

function handler(event) {
  var req = event.request;
  var h = req.headers;
  var ua = h['user-agent'] ? h['user-agent'].value : '';
  var host = h.host ? h.host.value.toLowerCase() : '';
  var uri = req.uri;

  if (uri !== '/robots.txt' && BLOCKED.test(ua)) {
    return { statusCode: 403, statusDescription: 'Forbidden' };
  }
  if (host.indexOf('www.') === 0) {
    return { statusCode: 301, statusDescription: 'Moved Permanently',
             headers: { location: { value: 'https://justinalydia.com' + uri } } };
  }
  if (uri.charAt(uri.length - 1) === '/') {
    req.uri = uri + 'index.html';
  } else if (uri.split('/').pop().indexOf('.') === -1) {
    return { statusCode: 301, statusDescription: 'Moved Permanently',
             headers: { location: { value: uri + '/' } } };
  }
  return req;
}
