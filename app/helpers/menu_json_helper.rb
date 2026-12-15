module MenuJsonHelper
  # The most of an item /menu.json lets a member add for a pickup day.
  MAX_REMAINING = 120

  # What's left under a limit once `ordered` are taken, 0 to MAX_REMAINING;
  # MAX_REMAINING when there's no limit.
  def menu_item_remaining(limit, ordered)
    return MAX_REMAINING if limit.blank?

    (limit - (ordered || 0)).clamp(0, MAX_REMAINING)
  end
end
