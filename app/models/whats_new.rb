# frozen_string_literal: true

# What's New: one entry per feature someone would notice, read from
# config/whats_new.yml so an entry ships in the same PR as its feature (the
# same setup as Corridor's).
#
# An entry describes a feature, so it is exactly as private as the feature.
# Every entry names its audience; a missing or unknown one raises rather than
# defaulting open, and filtering happens on the server so a hidden entry never
# reaches the browser.
#
# Every entry links to the feature and names what to highlight when you land:
# href is the page (or the fallback when `example` resolves to nothing, see
# WhatsNewExamples), and highlight is a data-whats-new key on that page.
#
# Every entry with PRs credits whoever landed them: landed_by holds GitHub
# logins, and `landers:` in the same file maps each to the name the page shows.
#
# Screenshots live in config/whats_new/screenshots/<entry key>/, outside
# public/, and WhatsNewController#screenshot serves them behind the entry's
# own audience check.
class WhatsNew
  PATH = Rails.root.join("config/whats_new.yml")
  SCREENSHOTS = Rails.root.join("config/whats_new/screenshots")
  REPO_URL = "https://github.com/kylefritz/motzi"

  # Which audiences each role reads (role_for). Staff read everything; pizza
  # chefs read chef and member entries; any other signed-in user reads member
  # entries only.
  AUDIENCES_BY_ROLE = {
    "admin" => %w[members chefs admins],
    "chef" => %w[members chefs],
    "member" => %w[members]
  }.freeze
  AUDIENCES = AUDIENCES_BY_ROLE.values.flatten.uniq.freeze
  KEY_FORMAT = /\A[a-z0-9-]+\z/

  # The reader's role, a key of AUDIENCES_BY_ROLE.
  def self.role_for(user)
    if user&.is_admin? then "admin"
    elsif user&.pizza_chef? then "chef"
    else "member"
    end
  end

  Screenshot = Data.define(:file, :alt, :width, :height, :path, :version) do
    def self.from(attrs, key:)
      attrs = attrs.to_h.transform_keys(&:to_sym)
      file = attrs[:file].to_s
      unless file.match?(/\A[a-z0-9-]+\.webp\z/)
        raise ArgumentError, "#{key}: a screenshot file looks like name.webp, got #{file.inspect}"
      end
      raise ArgumentError, "#{key}/#{file}: alt is required" if attrs[:alt].blank?

      # Built once from the file, never from a request.
      path = WhatsNew::SCREENSHOTS.join(key, file)
      width, height = WhatsNew.webp_size(path)
      # In the URL, so a replaced image isn't stuck behind a cached copy.
      version = path.exist? ? Digest::SHA256.file(path).hexdigest.first(10) : "0"
      new(file: file, alt: attrs[:alt], width: width, height: height, path: path, version: version)
    end

    def bytes = File.binread(path)

    # Taller than wide: the page shows it narrow rather than stretched.
    def phone? = width.present? && height.present? && height > width
  end

  Entry = Data.define(:date, :title, :body, :audience, :href, :highlight, :example, :prs, :landed_by, :key, :screenshots) do
    def self.from(attrs)
      attrs = attrs.to_h.transform_keys(&:to_sym)
      label = attrs[:title].inspect
      unless WhatsNew::AUDIENCES.include?(attrs[:audience])
        raise ArgumentError, "#{label}: audience must be one of #{WhatsNew::AUDIENCES.join(", ")}, got #{attrs[:audience].inspect}"
      end
      %i[href highlight].each do |field|
        raise ArgumentError, "#{label}: #{field} is required" if attrs[field].blank?
      end
      if attrs[:example].present? && !WhatsNewExamples::KINDS.include?(attrs[:example].to_s)
        raise ArgumentError, "#{label}: example must be one of #{WhatsNewExamples::KINDS.join(", ")}, got #{attrs[:example].inspect}"
      end

      # Who merged the PRs. A login with no name under `landers:` raises rather
      # than showing a bare handle.
      landers = WhatsNew.landers
      logins = Array(attrs[:landed_by]).map(&:to_s)
      raise ArgumentError, "#{label}: landed_by is required with prs" if Array(attrs[:prs]).any? && logins.empty?
      strangers = logins - landers.keys
      raise ArgumentError, "#{label}: no name under landers: for #{strangers.join(", ")}" if strangers.any?

      # The screenshots folder's name: the title, apostrophes dropped.
      key = attrs.fetch(:title).to_s.delete("'").parameterize
      screenshots = Array(attrs[:screenshots]).map { |shot| WhatsNew::Screenshot.from(shot, key: key) }
      new(date: attrs.fetch(:date).to_s, title: attrs.fetch(:title), body: attrs.fetch(:body),
          audience: attrs[:audience], href: attrs[:href], highlight: attrs[:highlight],
          example: attrs[:example].presence, prs: Array(attrs[:prs]),
          landed_by: logins.map { |login| landers.fetch(login) }.uniq, key: key, screenshots: screenshots)
    end

    def visible_to?(role:)
      WhatsNew::AUDIENCES_BY_ROLE.fetch(role.to_s, %w[members]).include?(audience)
    end

    def screenshot(file) = screenshots.find { |shot| shot.file == file }

    # The link carries the key the page highlights, whichever page it lands on.
    def link(example_href = nil)
      target = example_href.presence || href
      path, anchor = target.split("#", 2)
      joined = "#{path}#{path.include?("?") ? "&" : "?"}whats_new=#{highlight}"
      anchor ? "#{joined}##{anchor}" : joined
    end

    def as_page_json(example_href: nil, show_prs: false)
      {
        key: key, date: date, title: title, body: body, href: link(example_href),
        # Names only, so every reader sees the credit; PR links go to staff.
        landed_by: landed_by,
        screenshots: screenshots.map do |shot|
          { src: "/whats_new/screenshots/#{key}/#{shot.file}?v=#{shot.version}", alt: shot.alt,
            width: shot.width, height: shot.height, phone: shot.phone? }
        end,
        prs: show_prs ? prs.map { |n| { number: n, url: "#{WhatsNew::REPO_URL}/pull/#{n}" } } : []
      }
    end
  end

  # Loaded once; the file only changes with a deploy.
  def self.all
    @all ||= newest_first(file.fetch("entries").map { |attrs| Entry.from(attrs) }).freeze
  end

  # GitHub login => the name credited for landing a PR.
  def self.landers
    @landers ||= (file["landers"] || {}).to_h { |login, name| [ login.to_s, name.to_s ] }.freeze
  end

  def self.file
    @file ||= YAML.safe_load_file(PATH, permitted_classes: [ Date ]).freeze
  end

  # Within a date the file's order stands, so the biggest news can lead.
  def self.newest_first(entries)
    entries.group_by(&:date).sort.reverse.flat_map(&:last)
  end

  def self.visible_to(role:, entries: all)
    entries.select { |entry| entry.visible_to?(role: role) }
  end

  def self.find_visible(key, role:)
    visible_to(role: role).find { |entry| entry.key == key }
  end

  # What the page shows this user: their entries, each linked to a real
  # example where one exists. PR links go to staff only.
  def self.page_entries(user)
    role = role_for(user)
    examples = WhatsNewExamples.new(user)
    visible_to(role: role).map do |entry|
      entry.as_page_json(example_href: examples.href_for(entry), show_prs: role == "admin")
    end
  end

  # The newest date this role can read, so a chef's dot can't announce an
  # admin-only entry.
  def self.latest_date(role:, entries: all)
    visible_to(role: role, entries: entries).map(&:date).max
  end

  # The dot on the What's new menu item: something this user can read is
  # newer than their last visit.
  def self.unseen?(user, entries: all)
    return false unless user

    latest = latest_date(role: role_for(user), entries: entries)
    return false unless latest
    return true unless user.whats_new_seen_at

    latest > user.whats_new_seen_at.in_time_zone.to_date.iso8601
  end

  def self.mark_seen!(user)
    user&.update_column(:whats_new_seen_at, Time.current)
  end

  # Width and height from a WebP header (lossy VP8, lossless VP8L or extended
  # VP8X), so the page can size a shot before it loads. nil when the file is
  # missing or isn't a WebP; the tests catch both.
  def self.webp_size(path)
    head = File.binread(path, 30)
    return unless head && head.bytesize >= 30 && head[0, 4] == "RIFF" && head[8, 4] == "WEBP"

    case head[12, 4]
    when "VP8 " then head[26, 4].unpack("vv").map { |n| n & 0x3fff }
    when "VP8L"
      bits = head[21, 4].unpack1("V")
      [ (bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1 ]
    when "VP8X"
      [ head[24, 3], head[27, 3] ].map { |b| (b.bytes[0] | (b.bytes[1] << 8) | (b.bytes[2] << 16)) + 1 }
    end
  rescue Errno::ENOENT
    nil
  end
end
