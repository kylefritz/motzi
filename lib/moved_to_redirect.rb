# For a retired deployment: every request goes to the new host, with no
# exceptions. Set MOVED_TO=motzibread.com on Heroku once DNS points at
# Railway, so old motzibread.herokuapp.com links (emails, bookmarks) land on
# the live site, and nothing writes to the old, frozen database.
#
# Unlike CanonicalHostRedirect, webhooks and health checks aren't exempt:
# after the move they must not be handled here. GET and HEAD get a 301;
# every other method gets a 308, which keeps the method and body, so a client
# that follows redirects resends the POST to the new host (a 301 would turn
# it into a GET).
class MovedToRedirect
  def initialize(app, host)
    @app = app
    @host = host
  end

  def call(env)
    request = Rack::Request.new(env)
    status = request.get? || request.head? ? 301 : 308
    location = "https://#{@host}#{request.fullpath}"
    [ status, { "Content-Type" => "text/html", "Location" => location, "Cache-Control" => "no-store" }, [] ]
  end
end
