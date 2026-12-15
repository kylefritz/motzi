# A page of the marketing site, edited on the page itself by an admin (#544).
#
# A page is a list of sections, top to bottom. Each is one of:
#   builtin  a piece of one of the four original pages (its ERB partial is in
#            app/views/marketing_sections/builtin/; its words are MarketingCopy
#            blocks, stored in Setting.marketing_copy as before)
#   hero     a page title with an intro under it
#   text     a heading and text
#   photo    a heading and text beside a photo
#   button   a call-to-action button
#
# The four built-in pages (home, about, subscribe, contact) have no row until
# someone changes their layout, hides them or takes them out of the nav:
# MarketingPage.for("about") answers with an unsaved page that has the
# original sections, so the live site looks the same until someone edits.
# Every save is a PaperTrail version (MarketingHistory puts one back).
class MarketingPage < ApplicationRecord
  has_paper_trail
  has_many_attached :photos

  BUILT_IN = {
    "home" => { title: "Home", path: "/", nav: false,
                sections: %w[home_hero home_find_us home_menu home_neighbors home_instagram] },
    "about" => { title: "Our Process", path: "/about", nav: true,
                 sections: %w[about_hero about_sourcing about_milling about_fermentation about_motzi] },
    "subscribe" => { title: "How It Works", path: "/subscribe", nav: true,
                     sections: %w[subscribe_hero subscribe_menu subscribe_why subscribe_credits subscribe_signup] },
    "contact" => { title: "Contact Us", path: "/contact", nav: true,
                   sections: %w[contact_hero contact_details contact_form] }
  }.freeze

  SECTION_TYPES = %w[builtin hero text photo button].freeze
  # Built-in sections that can be moved within their page but never removed
  # (the banner is in the layout, not a section, so it can't be removed either)
  LOCKED_SECTIONS = %w[contact_form].freeze
  ADDABLE_TYPES = %w[text photo button].freeze
  SLUG_FORMAT = /\A[a-z0-9]+(-[a-z0-9]+)*\z/
  MAX_SECTIONS = 40
  PHOTO_TYPES = %w[image/jpeg image/png image/webp image/gif].freeze
  PHOTO_MAX_BYTES = 10.megabytes
  PHOTO_SIZE = { resize_to_limit: [ 1600, 1600 ] }.freeze

  validates :title, presence: true, length: { maximum: 80 }
  validates :slug, presence: true, uniqueness: true, length: { maximum: 60 }
  validates :slug, format: { with: SLUG_FORMAT, message: "can only have lowercase letters, numbers and dashes (like holiday-hours)" },
                   unless: :built_in?
  validate :slug_is_free, on: :create, unless: :built_in?
  validate :home_stays_up
  before_validation { self.title = MarketingCopy.utf8(title).squish if title }

  scope :custom, -> { where.not(slug: BUILT_IN.keys) }

  # The page for a slug: its row, or (for a built-in page nobody has changed)
  # an unsaved one with the original layout. nil for an unknown slug.
  def self.for(slug)
    slug = slug.to_s
    find_by(slug: slug) || (built_in(slug) if BUILT_IN.key?(slug))
  end

  def self.built_in(slug)
    info = BUILT_IN.fetch(slug)
    new(slug: slug, title: info[:title], show_in_nav: info[:nav], show_in_footer: info[:nav])
  end

  # Every page, built-in ones first, in the order the nav shows them
  def self.all_pages
    rows = all.index_by(&:slug)
    BUILT_IN.keys.map { |slug| rows[slug] || built_in(slug) } + rows.except(*BUILT_IN.keys).values.sort_by(&:id)
  end

  # Pass `pages` (all_pages) to read the table once for both the nav and the
  # footer (MarketingHelper#marketing_nav_pages does)
  def self.in_nav(pages = all_pages)
    pages.select { |p| p.show_in_nav? && !p.hidden? && p.slug != "home" }
  end

  def self.in_footer(pages = all_pages)
    pages.select { |p| p.show_in_footer? && !p.hidden? && p.slug != "home" }
  end

  # The slugs of added pages, for the last `/:slug` route, which every unknown
  # path (every bot's 404) asks. Kept in this process's memory, not Rails.cache:
  # Solid Cache is a database read too, which is what this saves. Production is
  # one Puma process (jobs run inside it), so clearing after a page changes is
  # enough; the few minutes' expiry covers a change made from another process
  # (a console).
  # (Tests start with a null store: their rolled-back pages would linger.)
  cattr_accessor :custom_slugs_store,
                 default: Rails.env.test? ? ActiveSupport::Cache::NullStore.new : ActiveSupport::Cache::MemoryStore.new(expires_in: 5.minutes)
  after_commit { custom_slugs_store.clear }

  def self.custom_slugs
    custom_slugs_store.fetch("slugs") { custom.pluck(:slug) }
  end

  def self.custom_slug?(slug)
    custom_slugs.include?(slug.to_s)
  end

  # First path segments the app already uses (/menu, /admin, /about…), which a
  # new page can't take
  def self.reserved_slugs
    @reserved_slugs ||= Rails.application.routes.routes
      .map { |route| route.path.spec.to_s.split("/")[1].to_s.sub(/\(.*/, "") }
      .reject { |segment| segment.blank? || segment.start_with?(":", "*") }
      .to_set.merge(BUILT_IN.keys).merge(%w[assets vite vite-dev vite-test packs public favicon.ico])
  end

  def built_in?
    BUILT_IN.key?(slug)
  end

  def path
    built_in? ? BUILT_IN[slug][:path] : "/#{slug}"
  end

  def default_sections
    return [] unless built_in?
    BUILT_IN[slug][:sections].map { |key| { "id" => key, "type" => "builtin", "key" => key } }
  end

  # The sections to show: the stored ones, else the built-in page's originals
  def layout
    sections.nil? ? default_sections : sections
  end

  # Takes the editor's sections, keeps only what a section can have, and
  # stores them. A built-in page put back to its original order stores nothing.
  def layout=(raw)
    cleaned = Array(raw).first(MAX_SECTIONS).filter_map { |s| clean_section(s) }
    # a locked section left out goes back at the end
    missing = default_sections.select { |s| LOCKED_SECTIONS.include?(s["key"]) } - cleaned
    cleaned.concat(missing)
    self.sections = built_in? && cleaned == default_sections ? nil : cleaned
  end

  # A new page starts with its title and one paragraph to type over
  def self.starter_sections(title)
    [
      { "id" => new_section_id, "type" => "hero", "heading" => title, "body" => "" },
      { "id" => new_section_id, "type" => "text", "heading" => "", "body" => "Write something here." }
    ]
  end

  def self.new_section_id
    "s#{SecureRandom.hex(5)}"
  end

  # The photo a section points at (a signed blob id from #attach_photo), if
  # it's still one of this page's photos
  def photo_for(section)
    signed = section["image"].presence or return
    blob = ActiveStorage::Blob.find_signed(signed) or return
    # the page's attachment rows (loaded once), not every photo's blob per section
    blob if photos.attachments.any? { |attachment| attachment.blob_id == blob.id }
  end

  # What's wrong with an uploaded photo, in words, or nil
  def self.photo_problem(upload)
    return "Photo is too big: #{PHOTO_MAX_BYTES / 1.megabyte} MB at most." if upload.size > PHOTO_MAX_BYTES

    # judged by its bytes alone: the name and the type the browser sent don't count
    type = Marcel::MimeType.for(upload.tempfile)
    upload.tempfile.rewind
    "Photo needs to be a picture (JPEG, PNG, WebP or GIF)." unless PHOTO_TYPES.include?(type)
  end

  private

  def clean_section(raw)
    raw = raw.to_h.stringify_keys
    type = MarketingCopy.utf8(raw["type"])
    return unless SECTION_TYPES.include?(type)

    id = MarketingCopy.utf8(raw["id"])[/\A[a-z0-9_]{1,40}\z/] || self.class.new_section_id
    case type
    when "builtin"
      key = MarketingCopy.utf8(raw["key"])
      { "id" => key, "type" => type, "key" => key } if built_in? && BUILT_IN[slug][:sections].include?(key)
    when "hero", "text"
      { "id" => id, "type" => type, "heading" => line(raw["heading"]), "body" => text(raw["body"]) }
    when "photo"
      { "id" => id, "type" => type, "heading" => line(raw["heading"]), "body" => text(raw["body"]),
        "image" => MarketingCopy.utf8(raw["image"]).first(1000).presence, "alt" => line(raw["alt"]),
        "side" => raw["side"] == "left" ? "left" : "right" }
    when "button"
      { "id" => id, "type" => type, "label" => line(raw["label"]).presence || "Learn more", "url" => safe_url(raw["url"]) }
    end
  end

  # MarketingCopy.utf8: a binary string must never reach the page or the JSON column
  def line(value)
    MarketingCopy.utf8(value).gsub(/\s+/, " ").strip.first(200)
  end

  def text(value)
    MarketingCopy.normalize(value).first(10_000)
  end

  # A button goes to a page on this site, a web address, an email or a phone
  def safe_url(value)
    url = MarketingCopy.utf8(value).strip.first(500)
    url.match?(%r{\A(/(?!/)|https?://|mailto:|tel:)}i) ? url : "/"
  end

  def slug_is_free
    errors.add(:slug, "is already used by another part of the site") if self.class.reserved_slugs.include?(slug)
  end

  def home_stays_up
    errors.add(:hidden, "can't be set on the home page") if slug == "home" && hidden?
  end
end
