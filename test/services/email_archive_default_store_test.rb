require "test_helper"
require "minitest/mock"

# Production never sets config.x.email_archive_store, and an unset config.x key
# is an empty ActiveSupport::OrderedOptions (truthy), not nil. The archive then
# used that Hash as its store and Hash#keys(prefix) raised ArgumentError on
# admin user pages. Regression for error_events #4105, #4107, #4108.
# Needs no DuckDB, so it runs everywhere.
class EmailArchiveDefaultStoreTest < ActiveSupport::TestCase
  test "falls back to S3 when config.x.email_archive_store is unset (error_events #4105, #4107, #4108)" do
    Rails.application.config.stub(:x, -> { Rails::Application::Configuration::Custom.new }) do
      assert_instance_of EmailArchive::S3Store, EmailArchive.default_store
    end
  end

  test "uses the configured store when one is set" do
    store = EmailArchive::DirStore.new(Dir.mktmpdir("email_archive_default_store"))
    custom = Rails::Application::Configuration::Custom.new
    custom.email_archive_store = store

    Rails.application.config.stub(:x, -> { custom }) do
      assert_same store, EmailArchive.default_store
    end
  end
end
