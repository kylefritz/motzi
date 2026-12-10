# assert_no_route :get, "/admin/order_items/1/edit"
#
# For checking that an action is switched off. A request to an unrouted admin
# path doesn't return a clean 404 in tests (it can bounce to sign-in), so ask
# the router directly.
module RouteAssertions
  def assert_no_route(verb, path)
    route = Rails.application.routes.recognize_path(path, method: verb)
    flunk "expected no route for #{verb.to_s.upcase} #{path}, got #{route.inspect}"
  rescue ActionController::RoutingError
    pass
  end
end

ActiveSupport.on_load(:action_dispatch_integration_test) { include RouteAssertions }
