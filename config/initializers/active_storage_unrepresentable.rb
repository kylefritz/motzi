# A preview or variant URL for a file that can't be shown as a picture (a PDF
# with no previewer installed, say) is a 404, not a 500. Old links live on in
# caches and other sites after the file or the server changes; the Railway
# image once shipped without poppler and every cached PDF preview link 500'd
# (error_events #4142, #4143, #4144).
Rails.application.config.to_prepare do
  ActiveStorage::Representations::BaseController.rescue_from(ActiveStorage::UnrepresentableError) do
    head :not_found
  end
end
