# Tells Kyle about each new request from the "Ask Kyle" button (#544). It goes
# to User.kyle.email alone (never email_list: his additional_email is Meg's).
# Without a Kyle user nothing is sent; the request is still stored.
class ChangeRequestMailer < ApplicationMailer
  layout false

  def self.recipient
    User.kyle&.email.presence
  end

  def new_request(change_request)
    @request = change_request
    @from = change_request.user.first_name.presence || "Someone"
    if change_request.picture.attached?
      attachments["request-#{change_request.id}.jpg"] = { mime_type: "image/jpeg", content: change_request.picture.download }
    end
    mail(
      to: self.class.recipient,
      subject: "Motzi request ##{change_request.id} from #{@from.squish}: #{change_request.body.squish.truncate(60).presence || 'a drawing'}"
    )
  end
end
