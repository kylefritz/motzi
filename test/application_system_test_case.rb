require "test_helper"

# Newer Chrome rejects origin "*" in Storage.clearDataForOrigin, which
# Capybara 3.40 sends after every test ("invalid argument: * is not a valid
# URL"). Clear cookies and the test server's own origin instead. Drop this
# once Capybara ships a fix.
module ChromeStorageClearFix
  private

  def execute_cdp(cmd, params = {})
    return super unless cmd == "Storage.clearDataForOrigin" && params[:origin] == "*"

    super("Network.clearBrowserCookies")
    server = Capybara.current_session.server
    super(cmd, params.merge(origin: "http://#{server.host}:#{server.port}")) if server
  end
end
Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeStorageClearFix)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  # Headless so it runs on CI; set SYSTEM_TEST_HEADFUL=1 to watch locally.
  driven_by :selenium, using: (ENV["SYSTEM_TEST_HEADFUL"] ? :chrome : :headless_chrome), screen_size: [ 1400, 1400 ]
end
