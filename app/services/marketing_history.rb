# The marketing site's saves, newest first, and putting one back (#544).
#
# Two things are versioned by PaperTrail: the words of the original blocks
# (Setting.marketing_copy) and each MarketingPage row (its sections, whether
# it's hidden, its place in the nav). Putting a save back restores that one
# thing to how it was just before the save; that is itself a new save, so it
# can be undone the same way.
class MarketingHistory
  Entry = Struct.new(:version, :at, :who, :what, keyword_init: true) do
    def id = version.id
  end

  class << self
    def entries(limit: 30)
      versions = PaperTrail::Version.where(item_type: "MarketingPage")
      if (setting = copy_setting)
        versions = versions.or(PaperTrail::Version.where(item_type: "RailsSettings::Base", item_id: setting.id))
      end
      versions = versions.order(created_at: :desc, id: :desc).limit(limit).to_a
      # saves of a page that no longer exists have nothing to put back
      pages = MarketingPage.where(id: versions.select { |v| v.item_type == "MarketingPage" }.map(&:item_id)).pluck(:id).to_set
      versions.select! { |v| v.item_type != "MarketingPage" || pages.include?(v.item_id) }
      users = User.where(id: versions.map(&:whodunnit).compact.uniq).index_by { |u| u.id.to_s }
      versions.map do |v|
        Entry.new(version: v, at: v.created_at, who: users[v.whodunnit]&.first_name || "Someone", what: describe(v))
      end
    end

    # Puts things back to how they were just before this save. Returns what
    # it restored, in words.
    def restore!(version_id)
      version = PaperTrail::Version.find(version_id)
      if version.item_type == "MarketingPage"
        restore_page(version)
      elsif copy_setting && version.item_type == "RailsSettings::Base" && version.item_id == copy_setting.id
        Setting.marketing_copy = copy_before(version)
        "the words"
      else
        raise ActiveRecord::RecordNotFound, "Not a marketing site save"
      end
    end

    private

    def copy_setting
      Setting.find_by(var: "marketing_copy")
    end

    # The words hash as it was before a version of the setting
    def copy_before(version)
      version.event == "create" ? {} : (version.reify&.value || {}).to_h
    end

    def copy_after(version)
      following = version.next
      following ? copy_before(following) : (Setting.marketing_copy || {}).to_h
    end

    def restore_page(version)
      if version.event == "update"
        page = version.reify
        page.save!
        return "“#{page.title}”"
      end

      page = MarketingPage.find_by(id: version.item_id) or raise ActiveRecord::RecordNotFound, "That page is gone"
      # before its first save a built-in page had its original layout; an
      # added page didn't exist, so it's hidden rather than deleted
      if page.built_in?
        info = MarketingPage::BUILT_IN[page.slug]
        page.update!(sections: nil, hidden: false, show_in_nav: info[:nav], show_in_footer: info[:nav])
      else
        page.update!(hidden: true)
      end
      "“#{page.title}”"
    end

    def describe(version)
      return describe_copy(version) unless version.item_type == "MarketingPage"

      page = MarketingPage.find_by(id: version.item_id)
      name = page ? "“#{page.title}”" : "a page"
      return "Started changing #{name}" if version.event == "create"

      changes = version.changeset
      parts = []
      parts << (changes["hidden"].last ? "hid it" : "showed it again") if changes.key?("hidden")
      parts << "changed its sections" if changes.key?("sections")
      parts << "renamed it" if changes.key?("title")
      parts << "changed where it's linked" if changes.key?("show_in_nav") || changes.key?("show_in_footer")
      "#{name}: #{parts.presence&.to_sentence || 'saved'}"
    rescue StandardError
      "A page was saved"
    end

    def describe_copy(version)
      before = copy_before(version)
      after = copy_after(version)
      keys = (before.keys | after.keys).reject { |k| before[k] == after[k] }
      labels = keys.filter_map { |k| MarketingCopy::BY_KEY[k] }
                   .map { |b| "#{MarketingCopy::PAGES[b.page][:name].sub(/ \(.*\)/, '')}: #{b.label}" }
      labels.any? ? "Words: #{labels.first(4).to_sentence}#{' and more' if labels.size > 4}" : "Words"
    rescue StandardError
      "Words"
    end
  end
end
