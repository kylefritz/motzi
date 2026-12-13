# Comp links (CompLink): dollars the bakery or the pizza kitchen gives
# someone as a link, to trade with them. Staff make bakery links here (or
# pizza ones); the kitchen makes pizza links at /admin/pizza/comp_links.
ActiveAdmin.register CompLink do
  menu parent: "Credits", label: "Comp links", priority: 3
  permit_params :kind, :amount, :recipient_name, :note
  actions :index, :show, :new, :create
  includes :created_by, :claimed_by
  config.sort_order = "created_at_desc"

  filter :kind, as: :select, collection: -> { CompLink::KINDS }
  filter :recipient_name
  filter :note
  filter :claimed_by_id_equals, label: "Claimed by (user id)"
  filter :created_at

  action_item :cancel, only: :show, if: -> { !resource.cancelled? } do
    link_to "Cancel link", cancel_admin_comp_link_path(resource), method: :post,
                                                                  data: { confirm: "Cancel this link? It stops working, and what's left of it can't be spent." }
  end

  member_action :cancel, method: :post do
    resource.cancel!
    redirect_to resource_path, notice: "Cancelled. The link doesn't work anymore."
  end

  index do
    column("Link") { |link| link_to link.display_name, admin_comp_link_path(link) }
    column(:kind) { |link| link.pizza? ? "Pizza" : "Bakery" }
    column :recipient_name
    column(:claimed_by) { |link| link.claimed_by ? auto_link(link.claimed_by) : "—" }
    column(:left) { |link| number_to_currency(link.remaining) }
    column(:status, &:status_label)
    column :created_by
    column :created_at
  end

  form do |f|
    f.semantic_errors(*f.object.errors.attribute_names)
    f.inputs "data-whats-new": "comp-links" do
      f.input :kind, as: :select, collection: [ [ "Bakery (weekly and holiday menus)", "bakery" ], [ "Pizza", "pizza" ] ],
                     include_blank: false, label: "For",
                     hint: "Bakery links only pay for what Motzi makes, never items from other makers (their fixed price goes on the card)."
      f.input :amount, label: "Amount ($)", input_html: { min: 1, max: 500, step: 0.01 }
      f.input :recipient_name, label: "Who's it for? (optional)"
      f.input :note, label: "Note (optional, staff only)", placeholder: "e.g. trade for the honey"
    end
    f.actions do
      f.action :submit, label: "Make the link"
      f.cancel_link
    end
  end

  show do |link|
    attributes_table do
      row(:amount) { number_to_currency(link.amount) }
      row(:kind) { link.pizza? ? "Pizza" : "Bakery" }
      row(:status, &:status_label)
      row(:left) { number_to_currency(link.remaining) }
      row :recipient_name
      row :note
      row :created_by
      row :claimed_by
      row :claimed_at
      row :cancelled_at
      row :created_at
    end

    if !link.claimed? && !link.cancelled?
      panel "Send it" do
        render "shared/comp_link_share", link: link
      end
    end

    panel "Spent on" do
      redemptions = link.comp_redemptions.includes(order: :menu).order(:created_at)
      if redemptions.empty?
        para "Nothing yet.", class: "empty-state"
      else
        table_for redemptions do
          column(:order) { |r| link_to "Order ##{r.order_id}", admin_order_path(r.order_id) }
          column(:menu) { |r| auto_link(r.order.menu) }
          column(:amount) { |r| number_to_currency(r.amount) }
          column :created_at
        end
      end
    end
  end

  controller do
    def build_new_resource
      super.tap { |link| link.kind ||= "bakery" }
    end

    def create
      @comp_link = CompLink.new(permitted_params[:comp_link].merge(created_by: current_user))
      if @comp_link.save
        redirect_to admin_comp_link_path(@comp_link), notice: "Comp link made. Send it below."
      else
        render :new, status: :unprocessable_content
      end
    end
  end
end
