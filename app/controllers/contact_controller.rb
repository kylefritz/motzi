class ContactController < MarketingController
  include TurnstileVerifiable

  self.page_slug = "contact"

  THANKS = "Thanks! We'll be in touch shortly. Is it urgent? You can reach us Tues – Sat at 443-272-1515.".freeze
  # A person takes longer than this to fill in a name, email and message.
  MIN_SECONDS_ON_FORM = 3

  def show
    @message = ContactMessage.new
  end

  def create
    # Honeypot: pretend success for bots without persisting.
    if params.dig(:contact_message, :website).present?
      redirect_to "/contact", notice: THANKS
      return
    end

    @message = ContactMessage.new(contact_message_params)
    @message.ip = request.remote_ip
    @message.user_agent = request.user_agent&.first(512)
    @message.spam_reasons = spam_reasons
    @message.spam = @message.spam_reasons.any?

    if @message.save
      # Flagged or not, the visitor sees the same thanks, so a bot learns nothing.
      # The job emails the bakery unless the message is spam (it stays in admin).
      ContactMessageTriageJob.perform_later(@message)
      redirect_to "/contact", notice: THANKS
    else
      render :show, status: :unprocessable_entity
    end
  end

  private

  def contact_message_params
    params.require(:contact_message).permit(:name, :email, :phone, :message)
  end

  # Signals that a person didn't fill in this form. Any one flags the message
  # as spam; it's still saved, just not emailed.
  def spam_reasons
    reasons = []
    reasons << "turnstile" if turnstile_failed?
    reasons << "too_fast" if submitted_too_fast?
    reasons
  end

  # A token Cloudflare rejects is a bot. No token at all is a bot too when the
  # post never loaded the page (no signed start time). But a person who loaded
  # the page and took their time can also send none: the widget hadn't
  # finished, or their phone blocked it (a real order on 12/19, from iPhone
  # Safari, was kept from the bakery this way). Theirs goes on to the
  # sales-pitch check like any message (ContactMessageTriageJob).
  def turnstile_failed?
    return false if ENV["TURNSTILE_SECRET_KEY"].blank?

    token = params["cf-turnstile-response"]
    if token.blank? && ContactMessage.form_started_at(params[:form_started])
      logger.info "[contact] no Turnstile token from a page that was loaded; left to the sales-pitch check"
      return false
    end

    !verify_turnstile_token(token, remoteip: request.remote_ip)
  end

  # The form carries a signed "rendered at" time. A missing or tampered one
  # (a page loaded before this shipped, say) is ignored; Turnstile covers bots
  # that post without loading the page.
  def submitted_too_fast?
    started = ContactMessage.form_started_at(params[:form_started]) or return false
    Time.current - started < MIN_SECONDS_ON_FORM
  end
end
