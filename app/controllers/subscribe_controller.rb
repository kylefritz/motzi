class SubscribeController < MarketingController
  self.page_slug = "subscribe"

  def show
    @bundles = CreditBundle.all
  end
end
