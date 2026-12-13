ActiveAdmin.register CreditItem do
  menu parent: "Credits", label: "Items", priority: 2
  permit_params :memo, :quantity, :user, :user_id
  includes :user

  filter :user_id_equals
  filter :memo
  filter :quantity
  filter :stripe_charge_amount

  # The member is a search box, not a select of every user.
  # /admin/credit_items/new?credit_item[user_id]=12 starts with that member.
  form do |f|
    f.semantic_errors(*f.object.errors.attribute_names)
    f.inputs do
      f.input :user_id, as: :user_picker, label: "Member"
      f.input :memo
      f.input :quantity
      # Not a column: create reads params[:notify_member] (the user page's
      # React form posts the same top-level key).
      if f.object.new_record?
        li class: "boolean input optional", id: "notify_member_input", "data-whats-new": "credit-notice" do
          # Plain tags: `label` and `input` here would be the form builder's
          text_node(label_tag("notify_member") do
            safe_join([ check_box_tag("notify_member", "1", false), " Email the member about it" ])
          end)
          para "They get the quantity, the memo and their new balance.", class: "inline-hints"
        end
      end
    end
    f.actions
  end

  index do
    selectable_column
    column :memo
    column :quantity
    column :user
    column :created_at
    column :price do |credit_item|
      if credit_item.stripe_charge_amount.present?
        a number_to_currency(credit_item.stripe_charge_amount), href: "https://dashboard.stripe.com/payments/#{credit_item.stripe_charge_id}", target: "_blank", title: "via Stripe #{credit_item.stripe_charge_id}"
      end
      if credit_item.stripe_receipt_url.present?
        a "receipt", href: credit_item.stripe_receipt_url, target: "_blank", title: "Stripe receipt"
      end
    end
    actions
  end

  controller do
    def create
      super do |success, _failure|
        notify_member if resource.persisted?
        success.html do
          if resource.persisted?
            ActivityEvent.log(
              action: "credits_added_by_admin",
              week_id: Time.zone.now.week_id,
              description: "#{resource.quantity} credits added to #{resource.user.name}",
              metadata: { credit_item_id: resource.id, user_id: resource.user_id, quantity: resource.quantity },
              user: current_admin_user
            )
          end
          redirect_to resource_path
        end
      end
    end

    private

    # "Email the member about it" was ticked: tell them what changed and
    # their new balance. A zero adjustment has nothing to say.
    def notify_member
      return unless ActiveModel::Type::Boolean.new.cast(params[:notify_member])
      return if resource.quantity.to_i.zero?

      ConfirmationMailer.with(credit_item: resource).credits_added_email.deliver_later
    end
  end
end
