class ApplicationRecord < ActiveRecord::Base
  self.abstract_class = true

  # ActiveAdmin/Ransack 4 requires explicit allowlists.
  # This app uses Ransack only in admin screens, so we allow model columns and
  # associations, except secrets and sign-in details: a q[...] filter on them
  # (q[encrypted_password_start]=$2a$...) would let anyone with admin read
  # them a character at a time.
  RANSACK_DENIED = %w[encrypted_password reset_password_token reset_password_sent_at remember_created_at].freeze
  RANSACK_DENIED_PATTERN = /(\A|_)(token|sign_in_ip)\z/

  def self.ransackable_attributes(_auth_object = nil)
    column_names.reject { |name| RANSACK_DENIED.include?(name) || RANSACK_DENIED_PATTERN.match?(name) }
  end

  def self.ransackable_associations(_auth_object = nil)
    reflect_on_all_associations.map { |association| association.name.to_s }
  end
end
