# Decides whether a new contact-form message goes to the bakery's inbox.
# Messages already flagged by the form (Turnstile, filled too fast) stay in
# admin under Spam. The rest are checked for sales pitches with Clef; a pitch is
# flagged too, and anything else is emailed. Nothing is deleted: staff can open
# Advanced → Contact Messages → Spam and press "Not spam" to send one on.
class ContactMessageTriageJob < ApplicationJob
  queue_as :default
  discard_on ActiveJob::DeserializationError

  def perform(contact_message)
    return if contact_message.spam? || contact_message.notified_at.present?

    score = SolicitationClassifier.score(contact_message)
    if score && score >= ContactMessage::SOLICITATION_THRESHOLD
      contact_message.mark_spam!(:solicitation, score: score)
    else
      contact_message.update!(spam_score: score) if score
      contact_message.notify_bakery!
    end
  end
end
