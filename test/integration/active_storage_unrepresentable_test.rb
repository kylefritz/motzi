require "test_helper"

# error_events #4142, #4143, #4144: a cached link to the preview of a PDF item
# image 500'd on Railway, whose image had no PDF previewer (poppler). The
# Dockerfile installs it now; a preview that still can't be made is a 404.
class ActiveStorageUnrepresentableTest < ActionDispatch::IntegrationTest
  setup do
    @item = items(:classic)
    @item.image.attach(io: file_fixture("letterpress.pdf").open, filename: "letterpress.pdf", content_type: "application/pdf")
  end

  test "a PDF preview link is a 404, not a 500, when there's no previewer (error_events #4142)" do
    path = Rails.application.routes.url_helpers.rails_representation_path(
      @item.image.representation(Item::MENU_IMAGE_SIZE), only_path: true
    )

    previewers = ActiveStorage.previewers
    ActiveStorage.previewers = []
    begin
      get path
    ensure
      ActiveStorage.previewers = previewers
    end

    assert_response :not_found
  end

  test "the production image installs a PDF previewer (error_events #4142)" do
    runtime_packages = Rails.root.join("Dockerfile").read[/FROM .* AS base.*?apt-get install[^\n]*/m]
    assert_includes runtime_packages, "poppler-utils"
  end
end
