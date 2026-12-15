# The on-page marketing editor's saves (#544). Admins only; everyone else
# gets a 404, the same as a page that doesn't exist.
class MarketingPagesController < ApplicationController
  # ApplicationController skips the CSRF check for the member site; these
  # writes are an admin's, so it's back on. marketing_editor.ts sends
  # X-CSRF-Token from the page's csrf_meta_tags.
  protect_from_forgery with: :exception, prepend: true
  skip_before_action :push_gon
  before_action :require_admin
  before_action :load_page

  # PATCH /marketing_pages/:slug  { copy: { block key => markdown }, reset: [block keys], sections: [...] }
  # Words of the original blocks go to Setting.marketing_copy (as Admin →
  # Marketing Site saves them); the page's sections go on its row. Both are
  # versioned, so MarketingHistory can put either back.
  def update
    ActiveRecord::Base.transaction do
      copy = params[:copy].present? ? params[:copy].permit(*MarketingCopy::BY_KEY.keys).to_h : {}
      reset = Array(params[:reset]).map(&:to_s)
      MarketingCopy.update!(copy, reset) if copy.present? || reset.present?
      if params.key?(:sections)
        @page.layout = Array(params[:sections]).map { |s| s.respond_to?(:to_unsafe_h) ? s.to_unsafe_h : s }
        @page.save! if @page.new_record? ? !@page.sections.nil? : @page.changed?
      end
    end
    render json: { ok: true, path: @page.path }
  rescue ActiveRecord::RecordInvalid => e
    render json: { error: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
  end

  # POST /marketing_pages/:slug/photos  (multipart, "photo")
  def photos
    upload = params[:photo]
    return render json: { error: "Choose a photo first." }, status: :unprocessable_entity unless upload.respond_to?(:tempfile)

    problem = MarketingPage.photo_problem(upload)
    return render json: { error: problem }, status: :unprocessable_entity if problem

    @page.save! if @page.new_record?
    blob = ActiveStorage::Blob.create_and_upload!(io: upload.tempfile, filename: upload.original_filename, content_type: upload.content_type)
    @page.photos.attach(blob)
    render json: { image: blob.signed_id, url: helpers.marketing_photo_path(blob) }
  end

  private

  def require_admin
    raise ActionController::RoutingError, "Not Found" unless marketing_editor?
  end

  def load_page
    @page = MarketingPage.for(params[:slug]) or raise ActionController::RoutingError, "Not Found"
  end
end
