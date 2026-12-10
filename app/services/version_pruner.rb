# One-time cleanup of PaperTrail history recorded before VersionPolicy:
#
# 1. Deletes noise: create versions of CHANGES_ONLY types, user updates that
#    only touched skipped/ignored fields, order updates that only touched the
#    Stripe fields, and the 2021-03-13 data fix that moved 18k line items to
#    pickup days.
# 2. Scrubs what remains: removes USER_SKIP fields (password hash, reset
#    token, sign-in IPs and times) from every user version's snapshot and
#    changes.
#
# Run with `rake versions:prune` (dry run) and `APPLY=1` to change data. Take
# a database backup first. Each rewritten row is loaded back and checked
# before it's saved; the run stops on the first one that doesn't match.
class VersionPruner
  BATCH = 1_000
  TIMESTAMPS = %w[updated_at].freeze
  BACKFILL_DAY = Date.new(2021, 3, 13)

  Plan = Struct.new(:create_noise, :user_noise, :order_noise, :backfill_noise, :user_scrub, keyword_init: true) do
    def delete_count = create_noise + user_noise.size + order_noise.size + backfill_noise.size
  end

  def initialize(log: ->(msg) { Rails.logger.info("[VersionPruner] #{msg}") })
    @log = log
  end

  def plan
    Plan.new(
      create_noise: create_noise_scope.count,
      user_noise: noise_ids("User", VersionPolicy::USER_SKIP + VersionPolicy::USER_IGNORE),
      order_noise: noise_ids("Order", VersionPolicy::ORDER_IGNORE),
      backfill_noise: noise_ids("OrderItem", %w[pickup_day_id], on: BACKFILL_DAY),
      user_scrub: user_versions_with_secrets.count
    )
  end

  # Returns the plan it carried out.
  def apply!(plan = self.plan)
    deleted = create_noise_scope.in_batches(of: BATCH).delete_all
    @log.call("deleted #{deleted} create versions of #{VersionPolicy::CHANGES_ONLY.join(', ')}")
    { "user" => plan.user_noise, "order" => plan.order_noise, "2021 backfill" => plan.backfill_noise }.each do |label, ids|
      ids.each_slice(BATCH) { |slice| PaperTrail::Version.where(id: slice).delete_all }
      @log.call("deleted #{ids.size} #{label} noise versions")
    end

    scrubbed = 0
    user_versions_with_secrets.find_each(batch_size: BATCH) do |version|
      attrs = {}
      %w[object object_changes].each do |column|
        text = version[column] or next
        cleaned = scrub(text)
        attrs[column] = cleaned if cleaned != text
      end
      next if attrs.empty?

      version.update_columns(attrs)
      scrubbed += 1
    end
    @log.call("scrubbed secrets and sign-in tracking from #{scrubbed} user versions")
    plan
  end

  # The YAML text without USER_SKIP keys. Old rows hold Time and IPAddr
  # objects that PaperTrail's safe loader refuses, so this uses the full
  # loader; the text is our own database's, not user input.
  def scrub(text)
    data = YAML.unsafe_load(text)
    return text unless data.is_a?(Hash) && data.keys.intersect?(VersionPolicy::USER_SKIP)

    kept = data.except(*VersionPolicy::USER_SKIP)
    cleaned = YAML.dump(kept)
    raise "scrubbed YAML doesn't round-trip" unless YAML.unsafe_load(cleaned) == kept

    cleaned
  end

  private

  def create_noise_scope
    PaperTrail::Version.where(item_type: VersionPolicy::CHANGES_ONLY, event: "create")
  end

  def user_versions_with_secrets
    pattern = "(?m)^(#{VersionPolicy::USER_SKIP.join('|')}):"
    PaperTrail::Version.where(item_type: "User").where("object ~ :p OR object_changes ~ :p", p: pattern)
  end

  # Update versions whose changes touched nothing but `fields` (and updated_at).
  def noise_ids(item_type, fields, on: nil)
    allowed = fields + TIMESTAMPS
    scope = PaperTrail::Version.where(item_type: item_type, event: "update").where.not(object_changes: nil)
    scope = scope.where(created_at: on.all_day) if on
    scope.select(:id, :object_changes).find_each(batch_size: BATCH).filter_map do |version|
      keys = changed_keys(version.object_changes)
      version.id if keys.any? && (keys - allowed).empty?
    end
  end

  def changed_keys(text)
    data = YAML.unsafe_load(text)
    data.is_a?(Hash) ? data.keys.map(&:to_s) : []
  end
end
