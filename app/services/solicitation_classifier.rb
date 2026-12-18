require "net/http"

# Asks Cloudflare's Clef model (Workers AI) how likely a contact-form message
# is a sales pitch aimed at the bakery, as opposed to someone who wants
# something from it. Returns a probability from 0 to 1, or nil when it isn't
# configured or the call fails: callers treat nil as "not spam" so a Cloudflare
# outage never keeps a customer's message from the bakery.
#
# Needs CLOUDFLARE_ACCOUNT_ID and CLOUDFLARE_AI_TOKEN (an API token with
# Workers AI Read). Clef bills input tokens only, $0.24 per million; a typical
# message is ~500 tokens, about $0.0001.
class SolicitationClassifier
  MODEL = "@cf/cloudflare/clef".freeze
  OPEN_TIMEOUT = 3
  READ_TIMEOUT = 10

  QUESTION = {
    type: "noul",
    instructions: "This message was sent through the contact form on the website of Motzi, a small " \
                  "neighborhood bakery in Baltimore. Is the sender trying to sell, pitch or promote " \
                  "something to the bakery (marketing, SEO, websites, software, lead generation, " \
                  "packaging, listings, services), rather than being a customer, neighbor, or business " \
                  "that wants to buy from, order from, or ask the bakery something?",
    criteria: {
      true: "A cold sales pitch, solicitation, promotion or automated spam aimed at the bakery.",
      false: "A real person or business asking about bread, orders, credits, gift cards, wholesale, " \
             "pickup, ingredients, or anything else they want from the bakery."
    }
  }.freeze

  def self.configured?
    ENV["CLOUDFLARE_ACCOUNT_ID"].present? && ENV["CLOUDFLARE_AI_TOKEN"].present?
  end

  def self.url
    "https://api.cloudflare.com/client/v4/accounts/#{ENV.fetch('CLOUDFLARE_ACCOUNT_ID')}/ai/run/#{MODEL}"
  end

  def self.score(contact_message)
    return nil unless configured?

    state = contact_message.slice(:name, :email, :phone, :message)
    body = { model: "clef", state: state, questions: { solicitation: QUESTION } }

    uri = URI(url)
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true,
                               open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT, write_timeout: READ_TIMEOUT) do |http|
      http.post(uri.path, body.to_json,
                "Authorization" => "Bearer #{ENV.fetch('CLOUDFLARE_AI_TOKEN')}", "Content-Type" => "application/json")
    end
    raise "Clef returned HTTP #{response.code}: #{response.body.to_s.first(200)}" unless response.is_a?(Net::HTTPSuccess)

    json = JSON.parse(response.body)
    (json["result"] || json).dig("answers", "solicitation", "noul")&.to_f
  rescue StandardError => e
    Rails.error.report(e, handled: true, severity: :warning, context: { contact_message_id: contact_message.id })
    nil
  end
end
