// The retired Heroku app `motzibread` runs only this: every request to
// motzibread.herokuapp.com goes to the live site, path and query kept.
// GET and HEAD get a 301; every other method gets a 308, which keeps the
// method and body (a 301 would turn a POST into a GET). Same behavior the
// Rails app had with MOVED_TO, without booting Rails.
//
// Each redirect logs one line. Heroku sends it to the log drain, and
// bin/heroku-redirects counts them, so we can tell when old links stop being
// used and the app can be cancelled.
const http = require("node:http");

const host = process.env.MOVED_TO || "motzibread.com";
const port = process.env.PORT || 3000;

http
  .createServer((req, res) => {
    const status = req.method === "GET" || req.method === "HEAD" ? 301 : 308;
    res.writeHead(status, {
      Location: `https://${host}${req.url}`,
      "Content-Type": "text/html",
      "Cache-Control": "no-store",
    });
    res.end();
    console.log(
      `redirect status=${status} method=${req.method} path=${JSON.stringify(req.url)}` +
        ` ua=${JSON.stringify(req.headers["user-agent"] || "")}` +
        ` ref=${JSON.stringify(req.headers.referer || "")}`
    );
  })
  .listen(port, () =>
    console.log(`redirecting to https://${host} on :${port}`)
  );
