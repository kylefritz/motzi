# "Ask Kyle to change something" (#544): the button admins and pizza chefs
# get on the marketing pages, /menu, /admin and the pizza kitchen
# (entrypoints/feedback.ts). Anyone else gets a 404. A chef sees only their
# own requests; admins see everyone's.
class ChangeRequestsController < ApplicationController
  # ApplicationController skips the CSRF check for the member site; staff
  # writes check it. askKyle.ts sends X-CSRF-Token from csrf_meta_tags.
  protect_from_forgery with: :exception, prepend: true
  skip_before_action :push_gon
  before_action :require_sender

  # GET /change_requests?page=/admin/pizza : this page's requests, newest first
  def index
    requests = ChangeRequest.visible_to(current_user).where(page: page_param).newest.limit(100).includes(:user, :picture_attachment)
    render json: { requests: requests.map { |r| as_json_for_widget(r) } }
  end

  def create
    request_ = ChangeRequest.new(
      user: current_user,
      page: page_param,
      link: params[:link].to_s.first(500).presence,
      body: params[:body].to_s.strip.first(ChangeRequest::MAX_BODY),
      view: params[:view].to_s.first(60).presence,
      viewport: params[:viewport].to_s[/\A\d{2,5}x\d{2,5}\z/],
      pins: ChangeRequest.clean_pins(params[:pins]),
      strokes: params[:strokes].to_i.clamp(0, 500)
    )
    if request_.save
      request_.attach_picture(params[:image])
      # Kyle hears about it by email (skipped when there is no Kyle user)
      ChangeRequestMailer.new_request(request_).deliver_later if ChangeRequestMailer.recipient
      render json: { ok: true, id: request_.id }, status: :created
    else
      render json: { error: request_.errors.full_messages.to_sentence }, status: :unprocessable_entity
    end
  end

  # GET /change_requests/:id/picture : the marked-up view sent with a request
  def picture
    request_ = ChangeRequest.visible_to(current_user).find(params[:id])
    raise ActiveRecord::RecordNotFound unless request_.picture.attached?

    send_data request_.picture.download, type: "image/jpeg", disposition: "inline"
  end

  private

  def require_sender
    raise ActionController::RoutingError, "Not Found" unless change_request_sender?
  end

  # The path a request was sent from, without its query
  def page_param
    path = params[:page].to_s.split("?").first.to_s.first(300)
    path.start_with?("/") ? path : "/"
  end

  def as_json_for_widget(r)
    {
      id: r.id, created: r.created_at.iso8601, author: r.user.first_name.presence || r.user.email,
      mine: r.user_id == current_user.id, body: r.body, view: r.view, pins: r.pins, strokes: r.strokes,
      status: r.status, reply: r.reply, resolved_by_url: r.resolved_by_url, resolved_by_label: r.resolved_by_label,
      has_image: r.picture.attached?
    }
  end
end
