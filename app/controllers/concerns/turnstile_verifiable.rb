module TurnstileVerifiable
  extend ActiveSupport::Concern

  TURNSTILE_VERIFY_URL = "https://challenges.cloudflare.com/turnstile/v0/siteverify"
  # Net::HTTP waits 60s by default; a slow Cloudflare would hold a Puma thread
  OPEN_TIMEOUT = 3
  READ_TIMEOUT = 5

  private

  def verify_turnstile_token(token, remoteip: nil)
    return false if token.blank?

    secret = ENV["TURNSTILE_SECRET_KEY"]
    return true if secret.blank?

    params = { secret: secret, response: token }
    params[:remoteip] = remoteip if remoteip

    uri = URI(TURNSTILE_VERIFY_URL)
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true,
                               open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT, write_timeout: READ_TIMEOUT) do |http|
      http.post(uri.path, URI.encode_www_form(params), "Content-Type" => "application/x-www-form-urlencoded")
    end
    JSON.parse(response.body)["success"] == true
  rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout, SocketError, Errno::ECONNREFUSED, Errno::EHOSTUNREACH => e
    Rails.logger.error("[Turnstile] Network error: #{e.class}: #{e.message}")
    true # fail open: don't block users because Cloudflare is unreachable
  rescue StandardError => e
    Rails.logger.error("[Turnstile] Unexpected error: #{e.class}: #{e.message}")
    false
  end
end
