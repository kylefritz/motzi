# /comp/<token>: someone Ezra or the bakery gave a comp link to (CompLink)
# opens it, gives their name and email, and the link is theirs. Then they
# order with it from the menu.
#
# Claiming never signs anyone in as an existing member. A new customer gets
# a guest account (as at guest checkout) and goes straight to the menu on
# their own menu link. An email that already belongs to a member gets the comp
# added to their account, but the menu link goes to their inbox, not to
# whoever typed the email: their menu link would let the typer act as them.
# Either way they're emailed the link and their balance.
class CompLinksController < ApplicationController
  skip_before_action :authenticate_user!
  # a public form: CSRF on (ApplicationController turns it off site-wide)
  protect_from_forgery with: :exception, prepend: true

  before_action :load_link

  def show
    return render(:cancelled, status: :gone) if @link.cancelled?
    return render(:show) unless @link.claimed?

    claimer = claimer_here
    return redirect_to(menu_path_for(claimer)) if claimer

    @masked_email = mask_email(@link.claimed_by.email) if @link.claimed_by
    render :claimed
  end

  def claim
    return redirect_to(comp_link_path(@link.token)) if @link.claimed? || @link.cancelled?

    @first_name = params[:first_name].to_s.strip
    @last_name = params[:last_name].to_s.strip
    @email = params[:email].to_s.strip.downcase
    @error = claim_problem
    return render(:show, status: :unprocessable_content) if @error

    member = User.find_by(email: @email)
    new_member = member.nil?
    claimed = User.transaction do
      member ||= User.create_guest!(first_name: @first_name, last_name: @last_name, email: @email)
      @link.claim!(member) || raise(ActiveRecord::Rollback)
    end
    # someone else claimed it a moment ago
    return redirect_to(comp_link_path(@link.token)) unless claimed

    logger.info "[comp_links] claimed comp_link_id=#{@link.id} user_id=#{member.id} new_member=#{new_member}"
    ConfirmationMailer.with(comp_link: @link).comp_link_email.deliver_later

    if new_member || member == current_user
      # this browser may come back to the link and go straight to the menu
      cookies.signed[claim_cookie] = { value: member.id, expires: 1.year, httponly: true }
      redirect_to menu_path_for(member), status: :see_other
    else
      @masked_email = mask_email(member.email)
      render :check_email
    end
  rescue ActiveRecord::RecordInvalid => e
    @error = e.record.errors.full_messages.to_sentence.presence || "That didn't work. Please try again."
    render :show, status: :unprocessable_content
  end

  # Sends the claimed link's email (their menu link) to the member it's
  # claimed by, never anywhere else
  def resend
    if @link.claimed? && !@link.cancelled? && @link.claimed_by
      ConfirmationMailer.with(comp_link: @link).comp_link_email.deliver_later
      logger.info "[comp_links] resent comp_link_id=#{@link.id} user_id=#{@link.claimed_by_id}"
      flash[:notice] = "We emailed it again to #{mask_email(@link.claimed_by.email)}."
    end
    redirect_to comp_link_path(@link.token), status: :see_other
  end

  private

  def load_link
    @link = CompLink.find_by(token: params[:token].to_s)
    render :missing, status: :not_found unless @link
  end

  # Their menu, signed in by their menu link, on the tab the comp is for
  def menu_path_for(member)
    current_menu_path(uid: member.hashid, anchor: (@link.pizza? ? "pizza" : nil))
  end

  def claim_cookie
    "comp_link_#{@link.id}"
  end

  # The member this link is claimed by, when it's them here: signed in, or
  # this browser claimed it
  def claimer_here
    claimer = @link.claimed_by
    return unless claimer
    return claimer if current_user == claimer
    claimer if cookies.signed[claim_cookie].to_i == claimer.id
  end

  def claim_problem
    return "Please tell us your first and last name." if @first_name.blank? || @last_name.blank?
    return "That email doesn't look right." unless @email.match?(Devise.email_regexp) && !User.no_email_address?(@email)

    nil
  end

  # "j•••@gmail.com"
  def mask_email(email)
    name, domain = email.to_s.split("@", 2)
    "#{name.to_s.first}•••@#{domain}"
  end
end
