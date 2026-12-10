# Setting is a subclass of the rails-settings-cached gem's RailsSettings::Base,
# so PaperTrail files its versions under that base class (item_type
# "RailsSettings::Base"). Versioning the base class, instead of Setting, gives
# that class PaperTrail's methods, so `version.reify` works on settings
# history. Setting inherits it; it must not call has_paper_trail itself, or
# every change would be recorded twice.
#
# to_prepare runs once the app's code can load (PaperTrail::Version is a
# model). The gem class is never reloaded, so set it up only once.
Rails.application.config.to_prepare do
  unless RailsSettings::Base.instance_variable_get(:@motzi_paper_trail)
    RailsSettings::Base.has_paper_trail
    RailsSettings::Base.instance_variable_set(:@motzi_paper_trail, true)
  end
end
