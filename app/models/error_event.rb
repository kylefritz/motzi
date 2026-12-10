require "digest"

class ErrorEvent < ApplicationRecord
  MESSAGE_LIMIT = 4_000
  BACKTRACE_LIMIT = 16_000
  STACK_FRAMES_FOR_PROMPT = 50

  SOURCES = %w[server browser job].freeze

  # 4xx noise we don't care about. Filtered in the Rails.error subscriber and
  # also as a defensive guard here so direct callers behave the same way.
  IGNORED_SERVER_EXCEPTIONS = %w[
    ActionController::RoutingError
    ActionController::ParameterMissing
    ActionController::InvalidAuthenticityToken
    ActionController::UnknownFormat
    ActionDispatch::Http::MimeNegotiation::InvalidType
    Mime::Type::InvalidMimeType
    ActiveRecord::RecordNotFound
  ].freeze

  belongs_to :user, optional: true

  validates :fingerprint, :source, :occurred_at, presence: true
  validates :source, inclusion: { in: SOURCES }

  scope :open, -> { where(resolved_at: nil) }
  scope :resolved, -> { where.not(resolved_at: nil) }
  scope :for_source, ->(s) { where(source: s) if s.present? }

  # The browser reporter tags 4xx responses (card declines, ordering closed)
  # with context.severity "warning": the server rejected the request on
  # purpose, the app did not fail. Server-side warnings (e.g. uptime outages)
  # are still failures, so this only applies to browser events.
  REJECTED_REQUEST_SQL = "error_events.source = 'browser' AND " \
    "COALESCE(error_events.context->>'severity', '') IN ('warning', 'info')".freeze
  scope :rejected_requests, -> { where(REJECTED_REQUEST_SQL) }
  scope :failures, -> { where.not(REJECTED_REQUEST_SQL) }

  def self.record_server_exception(exception, request: nil, user: nil, context: {}, status_code: nil, source: "server")
    return if IGNORED_SERVER_EXCEPTIONS.include?(exception.class.name)

    backtrace = Array(exception.backtrace).first(200).join("\n")
    fingerprint = compute_fingerprint(
      error_class: exception.class.name,
      backtrace: exception.backtrace,
      url_path: request&.path
    )

    create!(
      fingerprint: fingerprint,
      source: SOURCES.include?(source) ? source : "server",
      error_class: exception.class.name,
      message: truncate_message(exception.message),
      backtrace: truncate_backtrace(backtrace),
      url: request&.path,
      http_method: request&.method,
      status_code: status_code,
      request_id: request&.request_id,
      request_data: build_request_data(request),
      context: sanitize_context(context),
      user_id: user&.id,
      environment: Rails.env,
      release: release_sha,
      occurred_at: Time.current
    )
  end

  def self.record_browser_exception(error_class:, message:, stack:, url:, context: {}, user: nil, request: nil)
    fingerprint = compute_fingerprint(
      error_class: error_class,
      backtrace: stack.to_s.lines,
      url_path: extract_path(url)
    )

    create!(
      fingerprint: fingerprint,
      source: "browser",
      error_class: error_class.presence || "Error",
      message: truncate_message(message),
      backtrace: truncate_backtrace(stack.to_s),
      url: extract_path(url),
      http_method: nil,
      status_code: nil,
      request_id: request&.request_id,
      request_data: build_request_data(request),
      context: sanitize_context(context),
      user_id: user&.id,
      environment: Rails.env,
      release: release_sha,
      occurred_at: Time.current
    )
  end

  # The error reporter's context can contain live objects — Rails puts the
  # controller instance in the execution context, and serializing that to
  # jsonb recurses through request/response/middleware until SystemStackError.
  # Keep JSON-safe primitives; everything else becomes its class name.
  def self.sanitize_context(value, depth: 0)
    return { "value" => sanitize_context(value, depth: 1) } if depth.zero? && !value.is_a?(Hash)
    return "[too deep]" if depth > 6 && (value.is_a?(Hash) || value.is_a?(Array))

    case value
    when Hash
      value.each_with_object({}) { |(k, v), h| h[sanitize_utf8(k.to_s)] = sanitize_context(v, depth: depth + 1) }
    when Array
      value.first(50).map { |v| sanitize_context(v, depth: depth + 1) }
    when String
      sanitize_utf8(value)[0, MESSAGE_LIMIT]
    when Numeric, TrueClass, FalseClass, NilClass, Symbol
      value
    else
      "#<#{value.class.name}>"
    end
  end

  def self.compute_fingerprint(error_class:, backtrace:, url_path:)
    top_app_frame = Array(backtrace).find { |line| line.to_s.include?("/app/") } || Array(backtrace).first || ""
    Digest::SHA1.hexdigest([ error_class, top_app_frame.to_s.split(":").first(2).join(":"), url_path ].join("|"))[0, 16]
  end

  # Which release an error came from: the commit Railway deployed
  # (RAILWAY_GIT_COMMIT_SHA, set for GitHub deploys), or GIT_COMMIT if set by
  # hand. A `railway up` deploy has no commit, so fall back to its deployment id.
  RELEASE_ENV_KEYS = %w[RAILWAY_GIT_COMMIT_SHA GIT_COMMIT RAILWAY_DEPLOYMENT_ID].freeze

  def self.release_sha
    @release_sha ||= release_from(ENV)
  end

  def self.release_from(env)
    RELEASE_ENV_KEYS.each { |key| return env[key] if env[key].present? }
    nil
  end

  def self.truncate_message(str)
    return nil if str.nil?
    str = sanitize_utf8(str)
    str.length > MESSAGE_LIMIT ? str[0, MESSAGE_LIMIT] : str
  end

  def self.truncate_backtrace(str)
    return nil if str.nil?
    str = sanitize_utf8(str)
    str.length > BACKTRACE_LIMIT ? str[0, BACKTRACE_LIMIT] : str
  end

  # Exception messages can carry binary (ASCII-8BIT) or invalid UTF-8 — e.g.
  # encoding errors quote the offending bytes. Postgres text columns reject
  # those, which would make recording the error raise a second error.
  def self.sanitize_utf8(str)
    str = str.to_s
    str = str.dup.force_encoding(Encoding::UTF_8) unless str.encoding == Encoding::UTF_8
    str.valid_encoding? ? str : str.scrub("\u{FFFD}")
  end

  def self.build_request_data(request)
    return {} unless request

    filtered = filtered_params(request)
    {
      "params" => filtered,
      "ip" => request.remote_ip,
      "user_agent" => request.user_agent,
      "referer" => request.referer
    }.compact
  rescue StandardError
    {}
  end

  def self.filtered_params(request)
    params = request.respond_to?(:filtered_parameters) ? request.filtered_parameters : (request.params rescue {})
    # NB: ActionDispatch::Http::ParameterFilter was removed in Rails 7.1+;
    # referencing it here used to NameError into the rescue, silently
    # recording empty params for every event.
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    filter.filter(params || {})
  rescue StandardError
    {}
  end

  def self.extract_path(url)
    return nil if url.blank?
    URI.parse(url).path
  rescue URI::InvalidURIError
    url.to_s.split("?", 2).first
  end

  def resolved?
    resolved_at.present?
  end

  def resolve_group!
    self.class.where(fingerprint: fingerprint, resolved_at: nil).update_all(resolved_at: Time.current, updated_at: Time.current)
  end

  def unresolve_group!
    self.class.where(fingerprint: fingerprint).where.not(resolved_at: nil).update_all(resolved_at: nil, updated_at: Time.current)
  end

  def siblings(limit: 20)
    self.class.where(fingerprint: fingerprint).where.not(id: id).order(occurred_at: :desc).limit(limit)
  end

  def to_claude_prompt
    user_line =
      if user
        "- **User**: #{user.email} (id: #{user.id})"
      else
        "- **User**: anonymous"
      end

    request_json =
      if request_data.present?
        JSON.pretty_generate(request_data)
      else
        "{}"
      end

    context_json =
      if context.present?
        JSON.pretty_generate(context)
      else
        "{}"
      end

    stack_lines = backtrace.to_s.split("\n").first(STACK_FRAMES_FOR_PROMPT).join("\n")
    url_line =
      if url.present? && http_method.present?
        "- **URL**: #{http_method} #{url}"
      elsif url.present?
        "- **URL**: #{url}"
      else
        nil
      end

    lines = []
    lines << "## #{error_class}: #{message}"
    lines << ""
    lines << "- **Source**: #{source}"
    lines << url_line if url_line
    lines << "- **Status**: #{status_code}" if status_code
    lines << user_line
    lines << "- **When**: #{occurred_at&.iso8601}"
    lines << "- **Env**: #{environment}#{release.present? ? " @ #{release[0, 12]}" : ""}"
    lines << "- **Request ID**: #{request_id}" if request_id.present?
    lines << ""
    lines << "### Stack trace"
    lines << "```"
    lines << stack_lines
    lines << "```"
    lines << ""
    lines << "### Request"
    lines << "```json"
    lines << request_json
    lines << "```"
    lines << ""
    lines << "### Context"
    lines << "```json"
    lines << context_json
    lines << "```"
    lines << ""
    lines << "### Regression test"
    lines << "Before fixing, write a Minitest that reproduces this error and fails. " \
             "Cite it in a comment or the test name as `error_events ##{id}` so " \
             "`rake error_events:untested` can tell it's covered."
    lines.join("\n")
  end
end
