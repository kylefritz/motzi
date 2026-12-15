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

  AXE_SOURCE_PATH = Rails.root.join("node_modules/axe-core/axe.min.js")

  # Injects axe-core (npm dev dependency) into the page and checks the whole
  # document, or only the element matching `within` (a CSS selector). Fails on
  # the `fail_on` impacts; the rest are printed so they stay visible.
  #
  # The default is critical only: the member menu still has serious ones
  # (color-contrast on .btn-secondary and .subscriber-info, no <html lang>).
  # A part with none, like the week picker, can hold itself to serious too.
  def assert_no_accessibility_violations(label, within: nil, fail_on: %w[critical])
    page.execute_script(AXE_SOURCE_PATH.read)
    violations = page.evaluate_async_script(<<~JS, within)
      const [selector, done] = [arguments[0], arguments[arguments.length - 1]];
      axe.run(selector || document, { resultTypes: ["violations"] })
        .then((results) => done(results.violations.map((v) => ({
          id: v.id, impact: v.impact, help: v.help,
          targets: v.nodes.map((n) => n.target.join(" ")).slice(0, 5)
        }))))
        .catch((error) => done([{ id: "axe-error", impact: "critical", help: String(error), targets: [] }]));
    JS

    summary = violations.map { |v| "#{v['impact']}: #{v['id']} (#{v['help']}) #{v['targets'].join(', ')}" }
    puts "\naxe #{label}:\n  #{summary.join("\n  ")}" if summary.any?

    failing = violations.select { |v| fail_on.include?(v["impact"]) }
    assert_empty failing, "#{fail_on.join('/')} accessibility violations on #{label}:\n#{summary.join("\n")}"
  end
end
