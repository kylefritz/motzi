# "Can't make it today?" from the pickup reminder email (#608). The link
# carries a signed token (PickupMove.token_for) good until the end of that
# pickup date. GET only asks; the move happens on the POST from that page, so
# a mail scanner opening the link changes nothing.
class PickupMovesController < ApplicationController
  # the token is the member's key; no sign-in
  skip_before_action :authenticate_user!
  before_action :load_move

  def show
    @from = @move.date
    @to_label = @move.possible? ? @move.label : nil
  end

  def create
    unless @move.possible?
      return redirect_to pickup_move_path(token: params[:token])
    end

    label = @move.label
    from = @move.date.strftime("%a %-m/%-d")
    @move.move!
    note = "#{@move.user.name} moved their pickup from #{from} to #{label} (reminder email link)"
    ActiveAdmin::Comment.create!(body: note, namespace: "admin", resource: @move.user, author: @move.user)
    ActivityEvent.log(action: "pickup_moved", week_id: Time.zone.now.week_id, description: note, user: @move.user,
                      metadata: { user_id: @move.user.id, from: @move.date.iso8601 })
    logger.info "[PickupMoves] user_id=#{@move.user.id} moved from #{@move.date} to #{label}"

    @moved_to = label
    render :done
  rescue PickupMove::Error
    redirect_to pickup_move_path(token: params[:token])
  end

  private

  def load_move
    @move = PickupMove.from_token(params[:token])
    render :expired, status: :not_found unless @move
  end
end
