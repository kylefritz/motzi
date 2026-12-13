# Never mail the placeholder address of a customer comped without an email
# (User::NO_EMAIL_DOMAIN); lib/no_email_interceptor.rb.
require "no_email_interceptor"

ActiveSupport.on_load(:action_mailer) do
  ActionMailer::Base.register_interceptor(NoEmailInterceptor)
end
