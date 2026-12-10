# In-process memory samples (SampleProcessMemoryJob) share dyno_metrics with
# the Heroku log-runtime-metrics rows. `source` tells them apart; existing rows
# all came from the Heroku logs.
class AddProcessSamplingToDynoMetrics < ActiveRecord::Migration[8.1]
  def change
    add_column :dyno_metrics, :source, :string, null: false, default: "heroku_log"
    add_column :dyno_metrics, :process_count, :integer
    add_column :dyno_metrics, :memory_threshold, :float
    add_column :dyno_metrics, :booted_at, :datetime
  end
end
