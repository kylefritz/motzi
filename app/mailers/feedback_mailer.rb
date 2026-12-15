class FeedbackMailer < OpsMailer
  def feedback_received
    @feedback = params[:feedback]
    return unless (to = OpsMailer.kyle_email)

    mail(to: to,
         subject: "Feedback from #{@feedback.source}") do |format|
      format.text
      format.mjml
    end
  end
end
