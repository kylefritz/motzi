# Comp links in the kitchen: dollars of pizza Ezra gives someone as a link,
# to trade with them (CompLink). They claim it with their email and spend it
# on the Pizza tab; Accounting keeps those dollars out of sales and the
# payout. A chef sees and cancels their own links; staff see every pizza link.
class Pizza::CompLinksController < Pizza::BaseController
  before_action :load_link, only: [ :show, :cancel ]

  def index
    @links = links.includes(:claimed_by, :created_by).newest_first.limit(100).to_a
    @remaining = CompLink.redeemed_by_link(@links.map(&:id))
  end

  def new
    @link = CompLink.new(kind: "pizza")
  end

  def create
    @link = CompLink.new(link_params.merge(kind: "pizza", created_by: current_user))
    if @link.save
      logger.info "[pizza] comp link comp_link_id=#{@link.id} amount=#{@link.amount} by=#{current_user.id}"
      redirect_to pizza_kitchen_comp_link_path(@link), status: :see_other
    else
      render :new, status: :unprocessable_content
    end
  end

  def show; end

  def cancel
    @link.cancel!
    logger.info "[pizza] cancelled comp_link_id=#{@link.id} by=#{current_user.id}"
    redirect_to pizza_kitchen_comp_link_path(@link), status: :see_other,
                notice: "Cancelled. The link doesn't work anymore#{', and what was left of it is gone' if @link.claimed?}."
  end

  private

  # A chef's own pizza links; staff see all of them
  def links
    current_user.is_admin? ? CompLink.pizza : CompLink.pizza.where(created_by: current_user)
  end

  def load_link
    @link = links.find(params[:id])
  end

  def link_params
    params.require(:comp_link).permit(:amount, :recipient_name, :note)
  end
end
