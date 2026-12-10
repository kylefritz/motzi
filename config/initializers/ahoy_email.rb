AhoyEmail.api = true

# ahoy_email 1.x only follows a click URL whose HMAC signature it wrote at send
# time, but redirects with a plain redirect_to, so Rails' open redirect
# protection 500s every link to an outside site (error_events #2785).
module AhoyEmailSignedRedirects
  def redirect_to(options = {}, response_options = {})
    super(options, response_options.merge(allow_other_host: true))
  end
end

Rails.application.config.to_prepare do
  Ahoy::MessagesController.prepend(AhoyEmailSignedRedirects)
end

# Record which service sent each email (Ahoy::Message#provider). The delivery
# method (HttpsMailDelivery) sets Mail::Message#delivery_provider once a
# provider takes the message; Mail runs its observers, ahoy_email's tracker
# among them, only after delivery, so the value is there when the row is saved.
Mail::Message.attr_accessor :delivery_provider unless Mail::Message.method_defined?(:delivery_provider)

ahoy_track = AhoyEmail.track_method
AhoyEmail.track_method = lambda do |data|
  provider = data[:message].delivery_provider
  data = data.merge(extra: (data[:extra] || {}).merge(provider: provider)) if provider
  ahoy_track.call(data)
end
