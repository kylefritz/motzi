# Tells Kyle about each new request from the "Ask Kyle" button (#544). It goes
# to User.kyle.email alone (never email_list: his additional_email is Meg's),
# from the ops address like the other mail to Kyle. Without a Kyle user nothing
# is sent; the request is still stored.
class ChangeRequestMailer < OpsMailer
  layout false

  def self.recipient
    OpsMailer.kyle_email
  end

  def new_request(change_request)
    return unless (to = self.class.recipient)

    @request = change_request
    @from = change_request.user.first_name.presence || "Someone"
    if change_request.picture.attached?
      attachments["request-#{change_request.id}.jpg"] = { mime_type: "image/jpeg", content: change_request.picture.download }
    end
    mail(
      to: to,
      subject: "Motzi request ##{change_request.id} from #{@from.squish}: #{change_request.body.squish.truncate(60).presence || 'a drawing'}"
    )
  end
end
