module MarketingHelper
  # A block of the marketing site's words (MarketingCopy), as HTML. For an
  # admin it's wrapped in an element the on-page editor (#544) can find and
  # make editable; visitors get exactly the HTML they always got.
  def copy(key)
    html = MarketingCopy.html(key)
    return html unless marketing_editor?

    kind = MarketingCopy.block(key).kind
    content_tag(kind == :line ? :span : :div, html, data: copy_data(key))
  end

  # What the editor needs to know about a block: its key and kind, and
  # whether it's been edited (then it offers "Put back the original")
  def copy_data(key)
    { copy_key: key, copy_kind: MarketingCopy.block(key).kind, copy_edited: MarketingCopy.edited?(key) || nil }
  end

  # The editor's attributes for an element that already holds a block's words
  # (an <address> of lines); nothing for visitors
  def copy_attrs(key)
    return "" unless marketing_editor?
    tag.attributes(data: copy_data(key))
  end

  # Several elements that are one block (the home page's taglines): wrapped
  # for the editor, bare for visitors
  def copy_lines_wrapper(key, **attrs, &block)
    inner = capture(&block)
    return inner unless marketing_editor?
    content_tag(:div, inner, **attrs, data: copy_data(key))
  end

  # An added section's editable field (heading, body, label)
  def field_attrs(name, kind)
    return "" unless marketing_editor?
    tag.attributes(data: { field: name, copy_kind: kind })
  end

  # A page's sections, top to bottom
  def marketing_sections(page)
    safe_join(page.layout.map { |section| marketing_section(page, section) })
  end

  def marketing_section(page, section)
    data = {}
    if marketing_editor?
      locked = MarketingPage::LOCKED_SECTIONS.include?(section["key"]) || nil
      data = { section_id: section["id"], section_type: section["type"], section_key: section["key"], section_locked: locked }.compact
    end
    partial = section["type"] == "builtin" ? "marketing_sections/builtin/#{section['key']}" : "marketing_sections/#{section['type']}"
    render partial, section: section, page: page, sec: tag.attributes(data: data), sec_data: data
  end

  # Where a photo section's picture is served from: a resized copy when it can
  # be resized, else the file itself
  def marketing_photo_path(blob)
    if blob.variable?
      rails_representation_path(blob.representation(MarketingPage::PHOTO_SIZE), only_path: true)
    else
      rails_blob_path(blob, only_path: true)
    end
  end

  # Nav and footer links: the built-in pages that aren't hidden, then added
  # pages that asked to be there
  def marketing_nav_pages(where)
    @marketing_all_pages ||= MarketingPage.all_pages # once per request, for nav and footer
    where == :footer ? MarketingPage.in_footer(@marketing_all_pages) : MarketingPage.in_nav(@marketing_all_pages)
  end

  NUMBERS_IN_WORDS = %w[one two three four five six seven eight nine ten eleven twelve].freeze
  WEEKS_PER_MONTH = 4.345

  # "three"; numbers outside one to twelve stay digits (NUMBERS_IN_WORDS[-1]
  # would make 0 "twelve")
  def count_in_words(n)
    n.between?(1, NUMBERS_IN_WORDS.size) ? NUMBERS_IN_WORDS[n - 1] : n.to_s
  end

  # Link to the currently-open holiday menu, or nil when none is active or
  # all its ordering deadlines have passed (Setting.holiday_menu_id lingers
  # after a holiday ends, so presence alone isn't enough).
  # Replaces the old Wix → Square holiday-preorder flow.
  def holiday_menu_link
    holiday = Menu.current_holiday
    return nil unless holiday&.can_publish?

    # /menu's holiday tab (not /menus/:id, a page for that menu alone), so
    # the Weekly tab is one tap away (MenuTabs reads the hash)
    # the same slug as MenuTabs' menuSlug
    slug = holiday.name.downcase.gsub(/[^a-z0-9]+/, "-").delete_prefix("-").delete_suffix("-")
    link_to(holiday.name, "/menu##{slug.presence || 'holiday'}", class: "marketing-nav-holiday")
  end

  # "Pizza Orders" in the nav while the week's pizza night is taking orders
  # (Maya, 12/16: more eyes for Ezra from casual visitors). Nothing before
  # launch (Setting.preorders_public), before the week's menu email opens it,
  # or once it's closed to members (a night still taking orders during
  # service counts as open).
  def pizza_menu_link
    return nil unless Setting.preorders_public?

    pizza = Menu.current_preorder
    return nil if pizza.nil? || pizza.not_open_yet? || pizza.closed_to_members?

    link_to("Pizza Orders", "/menu#pizza", class: "marketing-nav-pizza", "data-whats-new": "nav-pizza-orders")
  end

  # Subscription blurb derived from the same CreditBundle rows the sign-up
  # purchase flow charges, so marketing copy can't drift from checkout.
  # A bundle saved before credits and breads per week had to be positive
  # gets just its price, rather than dividing by zero on the public page.
  def subscription_option(bundle)
    price = number_to_currency(bundle.price, precision: (bundle.price % 1).zero? ? 0 : 2)
    headline = tag.strong("#{price} for #{pluralize(bundle.credits, 'credit')}")
    return headline unless bundle.credits.to_i.positive? && bundle.breads_per_week.to_d.positive?

    per_loaf = number_to_currency(bundle.price / bundle.credits)
    cadence = bundle.breads_per_week >= 1 ? "every week" : "every other week"
    months = (bundle.credits / bundle.breads_per_week / WEEKS_PER_MONTH).round
    duration = count_in_words(months)

    safe_join([
      headline,
      " (#{per_loaf} per loaf). This is one loaf of bread #{cadence} for #{duration} months."
    ])
  end
end
