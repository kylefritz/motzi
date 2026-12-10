# RailsSettings Model
class Setting < RailsSettings::Base
  # Versioned through RailsSettings::Base (config/initializers/paper_trail.rb).

  field :menu_id, type: :integer, default: nil
  field :holiday_menu_id, type: :integer, default: nil
  field :google_analytics_tracker, default: nil, type: :string
  field :automated_reminder_emails, default: true, type: :boolean
  field :leadtime_hours, default: 27, type: :integer
  field :reminder_hours, default: 3, type: :integer
  field :pickup_instructions, type: :string
  field :credit_purchase_note, type: :string
  field :signup_form_note, type: :string
  field :accepting_subscribers, default: true, type: :boolean
  field :anomaly_model, default: "claude-sonnet-5-5", type: :string
  # What "/" serves: "menu" redirects to the weekly menu (pre-#351 behavior);
  # "marketing" makes the marketing pages public. Flip it in Advanced → Settings.
  HOMEPAGES = %w[menu marketing].freeze
  field :homepage, default: "menu", type: :string, validates: { inclusion: { in: HOMEPAGES } }

  # Pizza pre-orders (#449) stay hidden until launch: for everyone but admins,
  # /pizza is a 404, orders to a pre-order menu are refused, and the /menu
  # banner and weekly-email block are left out. Admins see all of it, so staff
  # can try it on the live site. To launch, add a Setting in Advanced →
  # Settings with var "preorders_public" and value "true".
  field :preorders_public, default: false, type: :boolean

  # Whether members may pay for pizza with Motzi credits. Off while the bakery
  # and the guest chef work out if credits make sense for pizza: the Pizza tab
  # offers card only, and a new credit order is refused. Orders already paid
  # with credits can still be changed and cancelled. To turn it back on, add a
  # Setting in Advanced → Settings with var "pizza_credits" and value "true".
  field :pizza_credits, default: false, type: :boolean

  # Motzi's cut of a new pizza week's sales, in percent (the guest chef gets
  # the rest). Each week keeps its own rate (menus.motzi_cut_percent); admins
  # change both on the kitchen's Accounting tab.
  field :pizza_motzi_cut_percent, default: 10, type: :float

  # The guest chef's logo (an Active Storage blob id), uploaded in the pizza
  # kitchen. While the Pizza tab is open on /menu it takes the Motzi logo's
  # place. Blank: the Motzi logo stays. See PizzaKitchen.logo_path.
  field :pizza_logo_blob_id, type: :integer, default: nil

  # Edits to the marketing site's words, { block key => text }; see
  # MarketingCopy (Admin → Marketing Site). Blocks not here show their original.
  field :marketing_copy, type: :hash, default: {}

  def self.marketing_live?
    homepage == "marketing"
  end

  def self.pickup_instructions_html
    Menu::MARKDOWN.render(Setting.pickup_instructions || "").html_safe
  end

  def self.credit_purchase_note_html
    Menu::MARKDOWN.render(Setting.credit_purchase_note || "").html_safe
  end

  def self.signup_form_note_html
    Menu::MARKDOWN.render(Setting.signup_form_note || "").html_safe
  end

  def self.shop
    ShopConfig.shop
  end
end
