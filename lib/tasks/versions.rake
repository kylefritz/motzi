namespace :versions do
  desc "Delete noisy PaperTrail versions and scrub secrets from user versions (VersionPruner). " \
       "Dry run by default; APPLY=1 to change data, then VACUUM FULL versions. Take a DB backup first."
  task prune: :environment do
    pruner = VersionPruner.new(log: ->(msg) { puts msg })
    before = ActiveRecord::Base.connection.select_value("SELECT pg_total_relation_size('versions')")
    plan = pruner.plan
    total = PaperTrail::Version.count

    puts "versions: #{total} rows, #{ActiveSupport::NumberHelper.number_to_human_size(before)}"
    puts "  delete create noise (#{VersionPolicy::CHANGES_ONLY.join(', ')}): #{plan.create_noise}"
    puts "  delete user sign-in-only updates: #{plan.user_noise.size}"
    puts "  delete order Stripe-only updates: #{plan.order_noise.size}"
    puts "  delete #{VersionPruner::BACKFILL_DAY} line-item pickup-day backfill: #{plan.backfill_noise.size}"
    puts "  scrub secrets/sign-in fields from user versions: #{plan.user_scrub}"
    puts "  => #{total - plan.delete_count} rows left"

    unless ENV["APPLY"] == "1"
      puts "\nDry run. Re-run with APPLY=1 to change data (take a backup first)."
      next
    end

    pruner.apply!(plan)
    ActiveRecord::Base.connection.execute("VACUUM (FULL, ANALYZE) versions")
    after = ActiveRecord::Base.connection.select_value("SELECT pg_total_relation_size('versions')")
    puts "Done: #{PaperTrail::Version.count} rows, #{ActiveSupport::NumberHelper.number_to_human_size(after)} " \
         "(was #{ActiveSupport::NumberHelper.number_to_human_size(before)})"
  end
end
