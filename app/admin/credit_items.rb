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
    end
    f.actions
  end

  index do
    selectable_column
    id_column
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
      super do |success, failure|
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
  end
end
