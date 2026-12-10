# The guest chef's logo (Setting.pizza_logo_blob_id): it takes the Motzi
# logo's place in the site header while the Pizza tab is open. One logo for
# every week, so it's changed here rather than per week.
class Pizza::LogosController < Pizza::BaseController
  def update
    upload = params[:logo]
    back = params[:week].present? ? pizza_kitchen_week_path(params[:week], anchor: "logo") : pizza_kitchen_path(anchor: "logo")
    unless upload.is_a?(ActionDispatch::Http::UploadedFile)
      return redirect_to(back, alert: "Pick a picture to upload.", status: :see_other)
    end
    if (problem = Item.photo_problem(upload))
      return redirect_to(back, alert: problem.sub("Photo", "Logo"), status: :see_other)
    end

    PizzaKitchen.replace_logo!(upload)
    logger.info "[pizza] logo replaced by user_id=#{current_user.id}"
    redirect_to back, notice: "Saved the logo. It shows on the Pizza tab.", status: :see_other
  end

  def destroy
    PizzaKitchen.remove_logo!
    back = params[:week].present? ? pizza_kitchen_week_path(params[:week], anchor: "logo") : pizza_kitchen_path(anchor: "logo")
    redirect_to back, notice: "Logo removed. The Pizza tab shows the Motzi logo.", status: :see_other
  end
end
