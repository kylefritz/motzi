# The words on the marketing site (/, /about, /subscribe, /contact and the
# banner on every page), editable by the bakers in Admin → Marketing Site.
#
# Each block has an original text, here in code. An edit is stored in
# Setting.marketing_copy (a hash, versioned by PaperTrail like every
# Setting); a block nobody edited, or one put back to its original, isn't
# stored, so the original here keeps showing (and can change with the code).
# An emptied block is an edit too: it shows nothing (#544). "Put back the
# original" (reset!) is how the original returns.
#
# Kinds:
#   :line      one line of plain text (headings, the banner)
#   :lines     several short lines, one per line (the home page's taglines)
#   :markdown  paragraphs; **bold**, [link](https://…) and "- " lists
module MarketingCopy
  Block = Struct.new(:key, :page, :label, :kind, :original, :hint, keyword_init: true)

  PAGES = {
    "banner" => { name: "Banner (top of every page)", path: "/" },
    "home" => { name: "Home", path: "/" },
    "about" => { name: "Our Process", path: "/about" },
    "subscribe" => { name: "How It Works", path: "/subscribe" },
    "contact" => { name: "Contact Us", path: "/contact" },
    "checkout" => { name: "Checkout (on /menu)", path: "/menu" }
  }.freeze

  BLOCKS = [
    # --- checkout (the menu app, not the marketing site) ---
    { key: "pay_what_you_can", page: "checkout", label: "Pay what you can: the note above the price", kind: :markdown,
      original: "These are suggested prices based on our costs. We trust your assessment of what you can pay based on your individual situation, including not paying at all. If you are out of work or otherwise in a challenging financial situation please pay what you can or nothing at all. If you have the means to pay more we would welcome your support in providing for the community and ensuring our continued stability as a small business.",
      hint: "Shows at checkout when pay what you can is on" },

    # --- banner ---
    { key: "banner_cta", page: "banner", label: "First line", kind: :line,
      original: "Pre-order [Here](/menu) + Walk-ins Welcome",
      hint: "Links work: [words](/menu)" },
    { key: "banner_hours", page: "banner", label: "Second line (hours, holiday closings)", kind: :line,
      original: "Hours: Thrs/Fri noon – 6p & Sat 9a – 2p + at 32nd St Farmers’ Market & The Wine Source",
      hint: "Where to say you're closed for a break" },

    # --- home ---
    { key: "home_title", page: "home", label: "Big title", kind: :line, original: "Community Bakery" },
    { key: "home_taglines", page: "home", label: "Lines under the title", kind: :lines,
      original: "Locally Grown Grains\nFreshly Milled Flour",
      hint: "One per line" },
    { key: "home_find_us_heading", page: "home", label: "Find us: heading", kind: :line, original: "Find Us Here:" },
    { key: "home_find_us", page: "home", label: "Find us: text", kind: :markdown, original: <<~MD },
      Our storefront at **2801 Guilford Ave**

      - Thursday/Friday — noon to 6pm
      - Saturday — 9am to 2pm

      Or the **32nd St Farmers’ Market in Waverly**, Saturday 7am – noon.

      Purchase our loaves at [**The Wine Source**](https://www.thewinesource.com) (Hampden) & [**Chesapeake Farm to Table**](https://chesapeakefarmtotable.com).

      Find our bread on the menu: Le Comptoir du Vin, Dutch Courage, & Woodberry Kitchen.
    MD
    { key: "home_menu_heading", page: "home", label: "Weekly menu: heading", kind: :line, original: "Get the Weekly Menu" },
    { key: "home_menu", page: "home", label: "Weekly menu: text", kind: :markdown,
      original: "Sign up and we’ll email you the menu each week so you can preorder. Pre-buy credits if you like — a great way to support your local bakery and pay less per loaf." },
    { key: "home_neighbors_heading", page: "home", label: "Your neighbors: heading", kind: :line, original: "Your Neighbors" },
    { key: "home_neighbors", page: "home", label: "Your neighbors: text", kind: :markdown,
      original: "We’re **Maya Muñoz and Russell Trimmer**, bakers and owners. We live next to Motzi and are invested in the community because we love our Charles Village neighborhood of Harwood, Baltimore. We’re committed to the future of accessible food in our city by using the best that the Chesapeake region has to offer." },
    { key: "home_instagram_heading", page: "home", label: "Instagram: heading", kind: :line, original: "Follow us on Instagram" },

    # --- about ---
    { key: "about_title", page: "about", label: "Big title", kind: :line, original: "Our Process" },
    { key: "about_lede", page: "about", label: "Intro", kind: :markdown,
      original: "Every part of our process contributes to the flavor and nutrition of the bread. This starts with sourcing our grain from local farms. Next we mill the whole grain in-house to ensure the freshest, most nutrient dense flour possible. We then use sourdough starter or long fermentation, which amplifies flavor and bioavailability." },
    { key: "about_sourcing_heading", page: "about", label: "Sourcing: heading", kind: :line, original: "Local Sourcing" },
    { key: "about_sourcing", page: "about", label: "Sourcing: text", kind: :markdown, original: <<~MD },
      We work with farmers who are dedicated to building their soil health and fostering the biodiversity of their farms. Grains are a crucial piece of the puzzle for many small and medium sized farms in the MidAtlantic to remain economically and ecologically sustainable and free from the fossil fuel-based fertilizers that are the basis of industrial farming. These farmers steward older, flavorful varieties of grain and also work to develop new ones well suited to this region. See [here](https://commongrainalliance.org/) for more information about the local grain movement across the United States.

      We primarily source from:

      - Migrash Farm — Red Fife wheat, Bolles wheat, Abruzzi rye, Tuxpeño Corn, Spelt
      - Pecan Meadow Farms — Pennoll wheat
      - Buffalo Valley Pastures — Einkorn wheat
      - Next Step Produce — Buckwheat, Oats, Sunflower Seeds, Sesame Seeds
    MD
    { key: "about_sourcing_caption", page: "about", label: "Sourcing: photo caption", kind: :line,
      original: "Heinz Thomet of Next Step Produce | Photo by Raphaelle Lajoie" },
    { key: "about_milling_heading", page: "about", label: "Milling: heading", kind: :line, original: "Fresh Milling & Whole Grain" },
    { key: "about_milling", page: "about", label: "Milling: text", kind: :markdown, original: <<~MD },
      The flavor of flour is at its peak the moment it's milled. Over time the nutrients begin to [oxidize and degrade](https://eap.mcgill.ca/publications/EAP35.htm). Freshly milled flour simply tastes better! Your body knows the difference.

      We stone mill our flour fresh each week using a [Zentrofan mill](https://scotlandthebread.org/2016/07/31/an-innovative-mill-for-special-grain/) designed and built by a small family-run company in Germany. It is a marvel of engineering, producing consistently excellent whole grain flour so we can focus on the baking.
    MD
    { key: "about_fermentation_heading", page: "about", label: "Fermentation: heading", kind: :line, original: "Long Fermentation" },
    { key: "about_fermentation", page: "about", label: "Fermentation: text", kind: :markdown,
      original: "We use a blend of new and traditional artisan techniques to bring you tender bread with a crisp crust. This is possible by properly fermenting the dough - most often with sourdough - to make the bread more digestible and amplify the diverse flavors of the grains." },
    { key: "about_motzi_heading", page: "about", label: "Motzi: heading", kind: :line, original: "Motzi" },
    { key: "about_motzi", page: "about", label: "Motzi: text", kind: :markdown,
      original: "HaMotzi is Hebrew for [the blessing over bread](https://www.myjewishlearning.com/article/hamotzi-the-deeper-significance-of-the-blessing-over-bread/). The name reflects our belief that making bread is a sacred act. It is a reminder of all the work required to bring bread to the table as well as a promise of a world in which all are nourished and food abundant. We offer pay-what-you-can pricing, and encourage all to adjust our prices to whatever works for your weekly grocery budget. It is a great joy to bake for all our neighbors!" },

    # --- subscribe ---
    { key: "subscribe_title", page: "subscribe", label: "Big title", kind: :line, original: "How It Works" },
    { key: "subscribe_lede", page: "subscribe", label: "Intro", kind: :markdown,
      original: "Want our bread on a regular basis? Sign up for our weekly menu email and preorder whatever looks good — no commitment. If you like, pre-buy credits for a discount on each loaf while supporting our business with funds up front." },
    { key: "subscribe_menu_heading", page: "subscribe", label: "Weekly menu: heading", kind: :line, original: "The Weekly Menu" },
    { key: "subscribe_menu", page: "subscribe", label: "Weekly menu: text", kind: :markdown,
      original: "Create an account and we'll email you the menu each week. Preorder right from the email — preorders are due by 9pm the day before pickup. Pickup is from our storefront during regular business hours; preorders cannot be picked up from the farmers market." },
    { key: "subscribe_why_heading", page: "subscribe", label: "Why credits: heading", kind: :line, original: "Why Buy Credits?" },
    { key: "subscribe_why", page: "subscribe", label: "Why credits: text", kind: :markdown,
      original: "Credits feature per-loaf discounts, occasional special loaves, and guarantee you get your favorite loaf even when we're sold out for general sale. Pre-buying also provides financial stability to us as a neighborhood business. Win-win for both us and you!" },
    { key: "subscribe_credits_heading", page: "subscribe", label: "Credits: heading", kind: :line, original: "Credits -" },
    { key: "subscribe_credits_before", page: "subscribe", label: "Credits: text before the bundle list", kind: :markdown,
      original: "Pre-buy credits up front and redeem them for loaves when you preorder. Credits cannot be used in store.",
      hint: "The bundles and their prices come from Credits → Bundles and aren't edited here" },
    { key: "subscribe_credits_after", page: "subscribe", label: "Credits: text after the bundle list", kind: :markdown, original: <<~MD },
      Item selection includes occasional specials for credit holders. Challah and holiday items are not generally included for purchase with credits.

      Order regularly or not. Credits are meant to be used, however we understand that schedules shift. Use multiple credits in a week or none. Your credits will never expire.

      Questions? [Shoot us a message](/contact), we'd love to hear from you.
    MD

    # --- contact ---
    { key: "contact_title", page: "contact", label: "Big title", kind: :line, original: "Contact Us" },
    { key: "contact_lede", page: "contact", label: "Intro", kind: :line, original: "We'd love to hear from you!" },
    { key: "contact_address", page: "contact", label: "Address", kind: :lines,
      original: "2801 Guilford Ave\nBaltimore, MD 21218", hint: "One per line" },
    { key: "contact_phone", page: "contact", label: "Phone", kind: :line,
      original: "**Phone:** [443-272-1515](tel:+14432721515) (Tues – Sat)" }
  ].map { |attrs| Block.new(**attrs, original: attrs[:original].strip) }.freeze

  BY_KEY = BLOCKS.index_by(&:key).freeze

  # Links open in a new tab when they leave the site; a lone line break is
  # kept (for an address); raw HTML is shown as text. A link to anything but
  # a page on this site, a #section, http(s), mailto: or tel: (javascript:,
  # data:, //other-host) shows its words without a link.
  class Renderer < Redcarpet::Render::HTML
    SAFE_HREF = %r{\A(?:/(?!/)|#|https?://|mailto:|tel:)}i

    def self.safe_href?(href)
      href.to_s.match?(SAFE_HREF)
    end

    def initialize
      super(escape_html: true, hard_wrap: true)
    end

    def link(link, title, content)
      return content.to_s unless self.class.safe_href?(link)

      external = link.to_s.match?(%r{\Ahttps?://}i)
      attrs = { href: link, title: title.presence }
      attrs.merge!(target: "_blank", rel: "noopener") if external
      "<a #{attrs.compact.map { |k, v| %(#{k}="#{ERB::Util.html_escape(v)}") }.join(' ')}>#{content}</a>"
    end
  end

  MARKDOWN = Redcarpet::Markdown.new(Renderer.new, autolink: true, no_intra_emphasis: true)

  module_function

  def block(key)
    BY_KEY.fetch(key.to_s)
  end

  def blocks_for(page)
    BLOCKS.select { |b| b.page == page }
  end

  # Every value as UTF-8: a string saved outside the admin form (a
  # `rails runner` in a container without a UTF-8 locale) can come back as
  # ASCII-8BIT, and one such string 500s every marketing page.
  def edits
    (Setting.marketing_copy || {}).to_h.stringify_keys.slice(*BY_KEY.keys)
                                  .transform_values { |value| utf8(value) }
  end

  def utf8(value)
    value.to_s.dup.force_encoding(Encoding::UTF_8).scrub
  end

  # The text a block shows now: the edit if there is one (an emptied block
  # shows nothing), else the original
  def text(key)
    edits.fetch(key.to_s) { block(key).original }
  end

  def edited?(key)
    edits.key?(key.to_s)
  end

  # Saves the form. A block that matches its original isn't stored; an
  # emptied one is stored as "" and shows nothing. `reset` names blocks to
  # put back to their original. Returns the keys that changed.
  def update!(texts, reset = [])
    before = edits
    after = before.dup
    texts.to_h.each do |key, value|
      next unless BY_KEY.key?(key.to_s)
      value = normalize(value)
      if value == block(key).original
        after.delete(key.to_s)
      else
        after[key.to_s] = value
      end
    end
    Array(reset).each { |key| after.delete(key.to_s) }
    Setting.marketing_copy = after unless after == before
    (before.keys | after.keys).reject { |k| before[k] == after[k] }
  end

  # Puts blocks back to their original words
  def reset!(*keys)
    update!({}, keys.flatten)
  end

  def normalize(value)
    utf8(value).gsub("\r\n", "\n").strip
  end

  # A :lines block, each line as inline HTML
  def lines(key)
    text(key).split(/\n+/).map(&:strip).compact_blank.map { |line| inline(line) }
  end

  def inline(markdown)
    MARKDOWN.render(markdown).strip.delete_prefix("<p>").delete_suffix("</p>").gsub("<br>\n", "<br>").html_safe # rubocop:disable Rails/OutputSafety
  end

  # HTML for a block. A :line renders inline (no <p>); :markdown as paragraphs.
  def html(key)
    return inline(text(key)) if block(key).kind == :line
    paragraphs(text(key))
  end

  # Markdown as paragraphs and lists (also used for the sections an admin
  # adds on the page, MarketingPage)
  def paragraphs(markdown)
    MARKDOWN.render(markdown.to_s).html_safe # rubocop:disable Rails/OutputSafety -- escape_html: true above
  end
end
