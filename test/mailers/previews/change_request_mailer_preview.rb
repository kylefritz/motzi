# Preview all emails at http://localhost:3000/rails/mailers/change_request_mailer
class ChangeRequestMailerPreview < ApplicationMailerPreview
  def new_request
    return missing("Need the User.kyle account (the notification's recipient).") unless User.kyle

    request = ChangeRequest.order(:created_at).last
    return missing("Need a ChangeRequest.") unless request

    ChangeRequestMailer.new_request(request)
  end
end
